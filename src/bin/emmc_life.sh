#!/bin/sh
#
# emmc_life.sh - show how much of the eMMC's life has been used.
#
# Reads the health registers that eMMC 5.0 and later chips report (JEDEC EXT_CSD
# bytes 267-269) and prints the estimate. Written for the SRM 1.x BusyBox shell
# (kernel 4.4), and also works on DSM. Run it as root. It only reads: if debugfs
# was not mounted it mounts it for the read and unmounts it again afterwards.
#
# The estimate is the chip's own, in steps of 10%, so "30-40%" means somewhere
# between 30% and 40% of the rated life is used. A chip that does not fill in
# the fields reports 0, which means "not reported", not "healthy".

DEBUGFS=/sys/kernel/debug
mounted_here=0

LOG_FILE="${LOG_FILE:-/var/packages/eMMCfix/etc/used.log}"
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE" 2>/dev/null
}

cleanup() {
    if [ "$mounted_here" = 1 ]; then
        umount "$DEBUGFS" 2>/dev/null
    fi
}
trap cleanup EXIT

if [ "$(id -u)" != "0" ] && [ -z "${EMMC_EXT_CSD:-}" ]; then
    echo "This script must be run as root." >&2
    exit 1
fi

# Hex digits to a decimal number
hex2dec() {
    printf '%d' "0x${1#0x}"
}

life_text() {
    case "$1" in
        0)         echo "not reported" ;;
        11)        echo "over 100%, estimated life exceeded" ;;
        [1-9]|10)  echo "$((($1 - 1) * 10))-$(($1 * 10))% used" ;;
        *)         echo "unknown value $1" ;;
    esac
}

eol_text() {
    case "$1" in
        0) echo "not reported" ;;
        1) echo "normal" ;;
        2) echo "warning, 80% of the reserved blocks are used" ;;
        3) echo "urgent, 90% of the reserved blocks are used" ;;
        *) echo "unknown value $1" ;;
    esac
}

# Make the list of ext_csd files to read
files=""
if [ -n "${EMMC_EXT_CSD:-}" ]; then
    # Test hook: read this file instead of the real card
    files="$EMMC_EXT_CSD"
else
    if ! grep -q " $DEBUGFS " /proc/mounts 2>/dev/null; then
        if mount -t debugfs none "$DEBUGFS" 2>/dev/null; then
            mounted_here=1
        else
            echo "Could not mount debugfs on $DEBUGFS." >&2
            exit 1
        fi
    fi
    for f in "$DEBUGFS"/mmc*/mmc*:*/ext_csd; do
        [ -r "$f" ] && files="$files $f"
    done
fi

if [ -z "$files" ]; then
    echo "No eMMC card found (no ext_csd file under $DEBUGFS)." >&2
    exit 1
fi

worst=0
any=0
for f in $files; do
    card=$(basename "$(dirname "$f")")
    sysdir="${EMMC_SYSFS_DIR:-/sys/bus/mmc/devices/$card}"

    # Card name, date and firmware, where the kernel shows them
    desc=""
    for item in name date fwrev; do
        [ -r "$sysdir/$item" ] && desc="$desc $item=$(cat "$sysdir/$item")"
    done
    echo "Card ${card}${desc}"

    rev=""
    pre=""
    ta=""
    tb=""

    if [ -r "$sysdir/life_time" ] && [ -r "$sysdir/pre_eol_info" ]; then
        # Newer kernels show the registers directly: "0x04 0x04" and "01"
        set -- $(cat "$sysdir/life_time")
        ta=$(hex2dec "$1")
        tb=$(hex2dec "$2")
        pre=$(hex2dec "$(cat "$sysdir/pre_eol_info")")
    else
        # Older kernels (SRM 1.x is 4.4): decode the register dump. One line of
        # 1024 hex characters, so byte N is at characters 2N+1 and 2N+2.
        size=$(wc -c < "$f" | tr -d ' ')
        if [ "$size" != "1025" ]; then
            echo "  Unexpected ext_csd size ($size bytes, expected 1025). Not decoding." >&2
            continue
        fi
        rev=$(hex2dec "$(cut -c385-386 "$f")")      # EXT_CSD_REV, byte 192
        if [ "$rev" -lt 7 ]; then
            echo "  EXT_CSD revision $rev: this chip is older than eMMC 5.0 and has no health registers."
            continue
        fi
        pre=$(hex2dec "$(cut -c535-536 "$f")")      # PRE_EOL_INFO, byte 267
        ta=$(hex2dec "$(cut -c537-538 "$f")")       # life time estimate A, byte 268
        tb=$(hex2dec "$(cut -c539-540 "$f")")       # life time estimate B, byte 269
    fi

    if [ -n "$rev" ]; then
        case "$rev" in
            7) echo "  EXT_CSD revision : 7 (eMMC 5.0)" ;;
            8) echo "  EXT_CSD revision : 8 (eMMC 5.1)" ;;
            *) echo "  EXT_CSD revision : $rev" ;;
        esac
    fi
    echo "  Pre-EOL info     : $pre ($(eol_text "$pre"))"
    echo "  Life time est. A : $ta ($(life_text "$ta"))"
    echo "  Life time est. B : $tb ($(life_text "$tb"))"

    any=1
    [ "$ta" -gt "$worst" ] && worst=$ta
    [ "$tb" -gt "$worst" ] && worst=$tb
done

if [ "$any" = 0 ]; then
    exit 1
fi

# Writes since the last boot. The kernel's counters restart at every boot, so this
# pairs them with the uptime. It is the only time base SRM gives us: the filesystem
# dates on SRM are 1 Jan 1970 and nothing records the router's total time in service.
up_file="${EMMC_UPTIME_FILE:-/proc/uptime}"
up=$(cut -d' ' -f1 "$up_file" 2>/dev/null | cut -d. -f1)
dev=""
for b in "$sysdir"/block/*; do
    [ -d "$b" ] && dev=$(basename "$b")
done
dev=${dev:-mmcblk0}
stat_file="${EMMC_STAT_FILE:-/sys/block/$dev/stat}"
since=""
short=""
if [ -r "$stat_file" ] && [ -n "$up" ] && [ "$up" -gt 0 ] 2>/dev/null; then
    sectors=$(awk '{print $7}' "$stat_file")
    echo
    #date
    since=$(awk -v s="$sectors" -v u="$up" -v d="$dev" 'BEGIN {
        gb = s * 512 / 1000000000
        days = u / 86400
        printf "Since boot: up %.1f days, %.1f GB written to %s (%.2f GB/day average)", days, gb, d, gb / days
    }')
    echo "$since"
    # Shorter version for the log, so a line fits in the UI's View Log window
    short=$(awk -v s="$sectors" -v u="$up" 'BEGIN {
        gb = s * 512 / 1000000000
        days = u / 86400
        printf "up %.1f days, %.1f GB written, %.2f GB/day avg", days, gb, gb / days
    }')
fi

echo
if [ "$worst" = 0 ]; then
    echo "eMMC life used: not reported by this chip"
    exit 2
fi
summary=$(life_text "$worst")
echo "eMMC life used: ${summary% used}"
# The writes since boot go in the log too, so the GB/day can be compared over time
log "eMMC life used: ${summary% used}"
if [ -n "$short" ]; then
    log "$short"
fi
exit 0
