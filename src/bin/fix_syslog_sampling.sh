#!/bin/sh
# Stops SRM's syslog-ng-service-status-sampling job from rewriting
# /etc/synosyslog/for_upgrading.conf every 10 seconds when nothing changed.
#
# Usage (as root):  fix_syslog_sampling.sh fix | restore
#   fix      backs up the stock job file next to this script, then installs
#            a version that only writes a value when it differs from the file
#   restore  puts the backup back
# The new job file is picked up the next time the router boots.
# Do NOT stop/start the job with initctl: on one RT2600ac (SRM 1.3.2) that was
# followed by an SRM sign-out and the loss of the user's desktop shortcuts.
# The cause was not confirmed, but a reboot is the safe way to apply this.
#
# i.e. Do not do this: 
# Then restart the job:  initctl stop syslog-ng-service-status-sampling
#                        initctl start syslog-ng-service-status-sampling

JOB=/etc/init/syslog-ng-service-status-sampling.conf
HERE=$(dirname "$0")
BAK="$HERE/syslog-ng-service-status-sampling.conf.orig"

[ "$(id -u)" = "0" ] || { echo "Run as root." >&2; exit 1; }
[ -f "$JOB" ] || { echo "$JOB not found." >&2; exit 1; }

case "$1" in
fix)
    if grep -q 'put localarchive_enable' "$JOB"; then
        echo "Already fixed."; exit 0
    fi
    # Only touch the file we recognise
    if ! grep -q 'for_upgrading.conf' "$JOB" || ! grep -q 'sleep 10' "$JOB"; then
        echo "$JOB is not the stock job; not changing it." >&2; exit 1
    fi
    [ -f "$BAK" ] || cp -p "$JOB" "$BAK" || { echo "Backup failed." >&2; exit 1; }
    cat > "$JOB.new" <<'JOBEOF'
author "System Application Team"
description     "sampling service status of syslog-ng for upgrading to SRM 1.4"

start on (stopped root-file-system) and (stopped hostname)

respawn
respawn limit unlimited

console log

script
    SET=/usr/syno/bin/synosetkeyvalue
    CONF="/etc/synosyslog/for_upgrading.conf"

    # Only write a value when it differs from what is already in the file.
    put() {
        grep -q "^$1=\"$2\"\$" "$CONF" 2>/dev/null || $SET "$CONF" "$1" "$2"
    }

    while true; do
        sleep 10

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-archive | grep 'run key is disable')" ]; then
            put localarchive_enable 1
        else
            put localarchive_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-client | grep 'run key is disable')" ]; then
            put client_enable 1
        else
            put client_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-bsd | grep 'run key is disable')" ]; then
            put server_enable 1
        else
            put server_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-ietf | grep 'run key is disable')" ]; then
            put server_ietf_enable 1
        else
            put server_ietf_enable 0
        fi
    done
end script
JOBEOF
    chmod --reference="$JOB" "$JOB.new" 2>/dev/null
    mv "$JOB.new" "$JOB" && echo "Installed. Backup: $BAK"
    ;;
restore)
    [ -f "$BAK" ] || { echo "No backup at $BAK" >&2; exit 1; }
    cp -p "$BAK" "$JOB" && echo "Restored the stock job file."
    ;;
*)
    echo "Usage: $0 fix | restore" >&2; exit 1 ;;
esac
