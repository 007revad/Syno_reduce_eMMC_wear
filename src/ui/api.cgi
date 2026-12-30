#!/bin/sh
# shebang needs to be sh as SRM does not have bash
#----------------------------------------------------------
# Reduce eMMC wear package - API CGI
#
#   GET  ?action=status    eMMC life, patch state, reboot needed
#   GET  ?action=getlog    last lines of used.log (written by emmc_life.sh)
# The patch is applied by postinst and removed by preuninst, not from here.
#----------------------------------------------------------

PKG_NAME="eMMCfix"
PKG_ROOT="/var/packages/${PKG_NAME}"
BIN_DIR="${PKG_ROOT}/target/bin"
FIX="${BIN_DIR}/fix_syslog_sampling.sh"   # only used for its status action
EMMC="${BIN_DIR}/emmc_life.sh"
LOG_FILE="${PKG_ROOT}/etc/api.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE" 2>/dev/null
}

# emmc_life.sh needs root. Run directly if the CGI is root, else try sudo.
run_root() {
    if [ "$(id -u)" = "0" ]; then
        "$@"
    else
        sudo -n "$@"
    fi
}

# Escape stdin for use inside a JSON string (newlines become \n)
json_escape() {
    tab=$(printf '\t')
    tr -d '\r' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e "s/${tab}/\\\\t/g" |
        awk 'NR > 1 { printf "%s", "\\n" } { printf "%s", $0 }'
}

# ACTION comes only from this list, so nothing from the request is ever used
# as a command or put in the JSON.
case "&${QUERY_STRING}&" in
    *"&action=status&"*)  ACTION="status" ;;
    *"&action=getlog&"*)  ACTION="getlog" ;;
    *)                    ACTION="" ;;
esac

echo "Content-Type: application/json; charset=utf-8"
echo "Cache-Control: no-store"
echo ""

# json_reply true|false "message" [emmc output]
json_reply() {
    ok="$1"
    msg=$(printf '%s' "$2" | json_escape)

    st=$("$FIX" status 2>/dev/null)
    patch=$(printf '%s\n' "$st" | sed -n 's/^patch=//p')
    reboot=$(printf '%s\n' "$st" | sed -n 's/^reboot=//p')
    case "$patch" in
        applied|stock|unknown|missing) ;;
        *) patch="unknown" ;;
    esac
    if [ "$reboot" = "yes" ]; then reboot="true"; else reboot="false"; fi

    printf '{"success":%s,"message":"%s","patch":"%s","reboot":%s' \
        "$ok" "$msg" "$patch" "$reboot"
    if [ $# -ge 3 ]; then
        printf ',"emmc":"%s"' "$(printf '%s' "$3" | json_escape)"
    fi
    printf '}\n'
}

log "Request: ACTION=${ACTION} METHOD=${REQUEST_METHOD} running as $(id -un 2>/dev/null) (uid=$(id -u))"

# Only a signed-in SRM administrator may continue. Anything unexpected is refused.
AUTH=/usr/syno/synoman/webman/modules/authenticate.cgi
GROUP_FILE=/etc/group

is_admin() {
    U="$1" awk -F: '
        $1 == "administrators" {
            n = split($4, a, ",")
            for (i = 1; i <= n; i++) if (a[i] == ENVIRON["U"]) found = 1
        }
        END { exit !found }' "$GROUP_FILE"
}

user=$("$AUTH" 2>/dev/null | head -n 1)
if [ -z "$user" ] || ! is_admin "$user"; then
    log "[ERROR] not authorised (user=[$user])"
    printf '{"success":false,"message":"Not authorised"}\n'
    exit 0
fi

case "$ACTION" in
status)
    out=$(run_root "$EMMC" 2>&1)
    log "emmc_life.sh exit=$?"
    json_reply true "" "$out"
    ;;

getlog)
    # used.log is written by root but is world-readable, so no root needed
    out=$(tail -n 500 "${PKG_ROOT}/etc/used.log" 2>/dev/null)
    printf '{"success":true,"log":"%s"}\n' "$(printf '%s' "$out" | json_escape)"
    ;;

*)
    log "[ERROR] Invalid action: ${QUERY_STRING}"
    json_reply false "Invalid action"
    ;;
esac

exit 0
