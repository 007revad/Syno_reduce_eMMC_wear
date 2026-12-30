#!/bin/sh
#
# satellite.sh - eMMC fix for SRM mesh satellites. Run as root on the main router.
#
# Usage:  satellite.sh list
#         satellite.sh {status|life} <serial>
#         satellite.sh {fix|restore} <serial|all>"
#         satellite.sh watch
#
# list     one line per satellite: serial <tab> model <tab> SRM version <tab> name
# status   patch=applied|stock|unknown|missing|unreachable  and  reboot=yes|no
# life     emmc_life.sh output, and appends to used_<serial>.log
# fix      patches the satellite's syslog sampling job
# restore  puts the stock job back
# watch    fix all, retried each minute while any satellite can't be patched

PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/syno/bin:/usr/syno/sbin"
MESH=/usr/syno/etc/mesh/mesh.conf
MODE=/usr/syno/etc/mesh/mesh_mode.conf
KEY=/usr/syno/etc/mesh/ssh/privatekeys/id_rsa
BIN=/var/packages/eMMCfix/target/bin
ETC=/var/packages/eMMCfix/etc
REMOTE=/root/fix_syslog_sampling.sh
TAB=$(printf '\t')

die() { echo "$1" >&2; exit 1; }

# serial, node_id, address, model, version, name
satellites() {
    awk '
    function val(s) { sub(/^[^:]*:[ \t]*/, "", s); sub(/,[ \t\r]*$/, "", s); gsub(/^"|"$/, "", s); gsub(/\t/, " ", s); return s }
    /"repeater_nodes"/            { inside = 1 }
    /"wireless_backhaul_setting"/ { inside = 0 }
    !inside { next }
    /"management_addr"[ \t]*:/ { addr = val($0) }
    /"name"[ \t]*:/            { name = val($0) }
    /"node_id"[ \t]*:/         { id = val($0) }
    /"serial"[ \t]*:/          { serial = val($0) }
    /"unique"[ \t]*:/          { model = val($0) }
    /"product_version"[ \t]*:/ { if (serial != "" && addr != "")
                                     printf "%s\t%s\t%s\t%s\t%s\t%s\n", serial, id, addr, model, val($0), name
                                 serial = id = addr = model = name = "" }
    ' "$MESH"
}

# Sets node_id, addr and name for a serial listed in mesh.conf
find_satellite() {
    case "$1" in ''|*[!A-Za-z0-9]*) die "Bad serial." ;; esac
    line=$(satellites | grep "^$1$TAB" | head -n 1)
    [ -n "$line" ] || die "No satellite with that serial."
    node_id=$(printf '%s\n' "$line" | cut -f2)
    addr=$(printf '%s\n' "$line" | cut -f3)
    name=$(printf '%s\n' "$line" | cut -f6)
    case "$node_id" in ''|*[!0-9]*) die "Bad node_id in mesh.conf." ;; esac
    case "$addr" in fe80:*) ;; *) die "Unexpected address in mesh.conf." ;; esac
    case "$addr" in *[!0-9A-Fa-f:]*) die "Unexpected address in mesh.conf." ;; esac
}

# Run a command on the satellite found above. The host key is saved on first
# contact and must match afterwards. A re-added satellite should get a new
# node_id, and so a new file.
remote() {
    hosts="$ETC/known_hosts_${serial}_${node_id}"
    strict=no
    [ -s "$hosts" ] && strict=yes
    ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=5 \
        -o ServerAliveInterval=5 -o ServerAliveCountMax=3 \
        -o UserKnownHostsFile="$hosts" -o StrictHostKeyChecking=$strict \
        "root@${addr}%lbr0" "$@"
}

patch_status() {
    remote 'sh -s status' < "$BIN/fix_syslog_sampling.sh" 2>/dev/null
}

# fix or restore. The script is copied over first so its backup stays beside it.
change() {
    st=$(patch_status) || { echo "$name: not reachable"; return 1; }
    case "$1:$st" in
        fix:*patch=applied*)   echo "$name: already fixed"; return 0 ;;
        restore:*patch=stock*) echo "$name: already stock"; return 0 ;;
    esac
    if out=$(remote "cat > $REMOTE && sh $REMOTE $1 </dev/null" < "$BIN/fix_syslog_sampling.sh" 2>&1); then
        echo "$name: $out"
    else
        echo "$name: $1 failed: $out"; return 1
    fi
}

[ "$(id -u)" = "0" ] || die "Run as root."
grep -q '^role=cap' "$MODE" 2>/dev/null || die "This is not the main mesh router."

action="$1"
serial="$2"

case "$action" in
list)
    satellites | cut -f1,4,5,6
    ;;
status)
    find_satellite "$serial"
    patch_status || { echo "patch=unreachable"; echo "reboot=no"; }
    ;;
life)
    find_satellite "$serial"
    out=$(remote 'f=/tmp/emmc_used.$$; LOG_FILE=$f sh -s; echo @@LOG@@; cat $f; rm -f $f' \
        < "$BIN/emmc_life.sh" 2>/dev/null) || die "$name: not reachable"
    printf '%s\n' "$out" | sed '/^@@LOG@@$/,$d'
    lines=$(printf '%s\n' "$out" | sed '1,/^@@LOG@@$/d')
    [ -z "$lines" ] || printf '%s\n' "$lines" >> "$ETC/used_${serial}.log"
    ;;
fix|restore)
    if [ "$serial" = all ]; then
        failed=0
        for serial in $(satellites | cut -f1); do
            ( find_satellite "$serial"; change "$action" ) || failed=1
        done
        exit $failed
    fi
    find_satellite "$serial"
    change "$action"
    ;;
watch)
    # A signal is acted on once the current patch attempt has finished
    trap 'exit 0' TERM INT
    tries=0
    while [ "$tries" -lt 15 ]; do
        out=$(sh "$0" fix all 2>&1) && failed=0 || failed=1
        [ -z "$out" ] || printf '%s\n' "$out" | sed "s/^/[$(date '+%Y-%m-%d %H:%M:%S')] /" >> "$ETC/satellite.log"
        [ "$failed" = 1 ] || exit 0
        tries=$((tries + 1))
        # wait can be interrupted by a signal, a foreground sleep can't
        sleep 60 &
        wait $!
    done
    ;;
*)
    die "Usage: $0 list | watch | {status|life} <serial> | {fix|restore} <serial|all>"
    ;;
esac
