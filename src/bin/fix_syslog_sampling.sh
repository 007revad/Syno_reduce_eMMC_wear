#!/bin/sh
#------------------------------------------------------------------------------
# Stops SRM's syslog-ng-service-status-sampling job from rewriting
# /etc/synosyslog/for_upgrading.conf every 10 seconds when nothing changed.
#
# Usage:  fix_syslog_sampling.sh fix | restore | status
#   fix      (root) backs up the stock job file, then installs a version that
#            only writes a value when it differs from the file
#   restore  (root) puts the backup back. With no backup (the fix was applied
#            before this script could save one) it writes the stock job itself
#   status   prints key=value lines and changes nothing:
#              patch=applied|stock|unknown|missing
#              reboot=yes|no     yes if fix or restore changed the job file
#                                and the job could not be restarted
#
# After changing the job file the job is restarted with synoservicectl, which
# was tested on an RT2600ac (SRM 1.3.2) and doesn't sign the user out of SRM.
# Do NOT use initctl stop/start for this: on that router it was followed by an
# SRM sign-out and the loss of the user's desktop shortcuts.
# If the restart fails, reboot=yes is reported until the router is rebooted.
#
# https://community.synology.com/enu/forum/2/post/270468
#------------------------------------------------------------------------------

JOB=/etc/init/syslog-ng-service-status-sampling.conf
HERE=$(dirname "$0")

# Keep the backup where a package upgrade (which replaces target/) can't delete it
PKG_ETC=/var/packages/eMMCfix/etc
if [ -d "$PKG_ETC" ]; then
    BAK="$PKG_ETC/syslog-ng-service-status-sampling.conf.orig"
else
    BAK="$HERE/syslog-ng-service-status-sampling.conf.orig"
fi

# /tmp is cleared at boot, so this file exists only until the next reboot
REBOOT_FLAG=/tmp/eMMCfix_reboot_needed

JOB_NAME=syslog-ng-service-status-sampling
PATH="$PATH:/usr/syno/sbin:/usr/syno/bin:/sbin:/bin"

# Make the running job use the changed job file. If it can't be restarted,
# leave the flag that tells the UI a reboot is needed.
apply_change() {
    if out=$(synoservicectl --restart "$JOB_NAME" 2>&1); then
        rm -f "$REBOOT_FLAG"
        echo "$out"
    else
        : > "$REBOOT_FLAG"
        echo "Could not restart $JOB_NAME ($out). Reboot to apply the change."
    fi
}

need_root() {
    [ "$(id -u)" = "0" ] || { echo "Run as root." >&2; exit 1; }
    [ -f "$JOB" ] || { echo "$JOB not found." >&2; exit 1; }
}

# The stock job, for when there is no backup. Copied from an MR2200ac.
write_stock() {
    cat <<'STOCKEOF'
author "System Application Team"
description     "sampling service status of syslog-ng for upgrading to SRM 1.4"

start on (stopped root-file-system) and (stopped hostname)

respawn
respawn limit unlimited

console log

script
    SET=/usr/syno/bin/synosetkeyvalue
    CONF="/etc/synosyslog/for_upgrading.conf"

    while true; do
        sleep 10

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-archive | grep 'run key is disable')" ]; then
            $SET "$CONF" localarchive_enable 1
        else
            $SET "$CONF" localarchive_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-client | grep 'run key is disable')" ]; then
            $SET "$CONF" client_enable 1
        else
            $SET "$CONF" client_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-bsd | grep 'run key is disable')" ]; then
            $SET "$CONF" server_enable 1
        else
            $SET "$CONF" server_enable 0
        fi

        if [ -z "$(/usr/syno/sbin/synoservicecfg --show-config syslog-ietf | grep 'run key is disable')" ]; then
            $SET "$CONF" server_ietf_enable 1
        else
            $SET "$CONF" server_ietf_enable 0
        fi
    done
end script
STOCKEOF
}

is_fixed() {
    grep -q 'put localarchive_enable' "$JOB"
}

is_stock() {
    grep -q 'for_upgrading.conf' "$JOB" && grep -q 'sleep 10' "$JOB"
}

case "$1" in
status)
    if [ ! -f "$JOB" ]; then
        echo "patch=missing"
    elif is_fixed; then
        echo "patch=applied"
    elif is_stock; then
        echo "patch=stock"
    else
        echo "patch=unknown"
    fi
    if [ -f "$REBOOT_FLAG" ]; then echo "reboot=yes"; else echo "reboot=no"; fi
    ;;
fix)
    need_root
    if is_fixed; then
        echo "Already fixed."; exit 0
    fi
    # Only touch the file we recognise
    if ! is_stock; then
        echo "$JOB is not the stock job; not changing it." >&2; exit 1
    fi
    # The job is the stock one here, so always refresh the backup. That keeps it
    # matching the current SRM version after an SRM update restores the stock job.
    cp -p "$JOB" "$BAK" || { echo "Backup failed." >&2; exit 1; }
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
    if mv "$JOB.new" "$JOB"; then
        echo "Installed. Backup: $BAK"
        apply_change
    else
        rm -f "$JOB.new"
        echo "Could not replace $JOB." >&2; exit 1
    fi
    ;;
restore)
    need_root
    if ! is_fixed; then
        echo "Not fixed, nothing to restore."; exit 0
    fi
    if [ -f "$BAK" ]; then
        if cp -p "$BAK" "$JOB"; then
            echo "Restored the stock job file."
            apply_change
        else
            echo "Could not restore $JOB." >&2; exit 1
        fi
    else
        write_stock > "$JOB.new" || { rm -f "$JOB.new"; echo "Could not write $JOB.new." >&2; exit 1; }
        chmod --reference="$JOB" "$JOB.new" 2>/dev/null || chmod 644 "$JOB.new"
        if mv "$JOB.new" "$JOB"; then
            echo "No backup found, so wrote the stock job file."
            apply_change
        else
            rm -f "$JOB.new"
            echo "Could not restore $JOB." >&2; exit 1
        fi
    fi
    ;;
*)
    echo "Usage: $0 fix | restore | status" >&2; exit 1 ;;
esac
