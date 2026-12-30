#!/bin/sh
# shebang needs to be sh as SRM does not have bash
#----------------------------------------------------------
# Reduce eMMC wear package - API CGI
#
#   GET  ?action=units              mesh satellites connected to this router
#   GET  ?action=status[&sat=SN]    eMMC life, patch state, reboot needed
#   GET  ?action=getlog[&sat=SN]    last lines of used.log or used_SN.log
#   POST ?action=fix[&sat=SN]       apply the patch
# Without sat= the action is for the router. The patch is also applied to the
# router by postinst, and removed from router and satellites by preuninst.
#----------------------------------------------------------

PKG_NAME="eMMCfix"
PKG_ROOT="/var/packages/${PKG_NAME}"
BIN_DIR="${PKG_ROOT}/target/bin"
FIX="${BIN_DIR}/fix_syslog_sampling.sh"   # only used for its status action
EMMC="${BIN_DIR}/emmc_life.sh"
SAT_SH="${BIN_DIR}/satellite.sh"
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
    *"&action=units&"*)   ACTION="units" ;;
    *"&action=fix&"*)     ACTION="fix" ;;
    *)                    ACTION="" ;;
esac

# A satellite serial: letters and digits only, as it becomes part of a file name.
# satellite.sh also checks it is listed in mesh.conf.
SERIAL=$(printf '%s\n' "$QUERY_STRING" | tr '&' '\n' | sed -n 's/^sat=//p' | head -n 1)
case "$SERIAL" in
    *[!A-Za-z0-9]*) SERIAL="invalid" ;;
esac

echo "Content-Type: application/json; charset=utf-8"
echo "Cache-Control: no-store"
echo ""

# json_reply true|false "message" "status output" [emmc output]
json_reply() {
    ok="$1"
    msg=$(printf '%s' "$2" | json_escape)

    patch=$(printf '%s\n' "$3" | sed -n 's/^patch=//p')
    reboot=$(printf '%s\n' "$3" | sed -n 's/^reboot=//p')
    case "$patch" in
        applied|stock|unknown|missing|unreachable) ;;
        *) patch="unknown" ;;
    esac
    if [ "$reboot" = "yes" ]; then reboot="true"; else reboot="false"; fi

    printf '{"success":%s,"message":"%s","patch":"%s","reboot":%s' \
        "$ok" "$msg" "$patch" "$reboot"
    if [ $# -ge 4 ]; then
        printf ',"emmc":"%s"' "$(printf '%s' "$4" | json_escape)"
    fi
    printf '}\n'
}

# Status lines for the selected unit
unit_status() {
    if [ -n "$SERIAL" ]; then
        run_root "$SAT_SH" status "$SERIAL" 2>/dev/null
    else
        "$FIX" status 2>/dev/null
    fi
}

# The satellite list as a JSON array
units_json() {
    tab=$(printf '\t')
    sep=""
    printf '['
    while IFS="$tab" read -r sn model ver name; do
        case "$sn" in ''|*[!A-Za-z0-9]*) continue ;; esac
        printf '%s{"serial":"%s","name":"%s"}' "$sep" "$sn" \
            "$(printf '%s' "${name:-$sn}" | json_escape)"
        sep=","
    done
    printf ']'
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

user=$("$AUTH" 2>/dev/null </dev/null | head -n 1)
if [ -z "$user" ] || ! is_admin "$user"; then
    log "[ERROR] not authorised (user=[$user])"
    printf '{"success":false,"message":"Not authorised"}\n'
    exit 0
fi

case "$ACTION" in
units)
    # Fails on a router that isn't a mesh router, which leaves the list empty
    list=$(run_root "$SAT_SH" list 2>/dev/null)
    printf '{"success":true,"satellites":%s}\n' "$(printf '%s\n' "$list" | units_json)"
    ;;

status)
    st=$(unit_status)
    if [ -z "$SERIAL" ]; then
        out=$(run_root "$EMMC" 2>&1)
        log "emmc_life.sh exit=$?"
    elif [ -z "$st" ]; then
        json_reply false "Could not read the satellite" ""
        exit 0
    elif printf '%s\n' "$st" | grep -q '^patch=unreachable$'; then
        out="The satellite is not reachable. It may be off or still starting."
    else
        out=$(run_root "$SAT_SH" life "$SERIAL" 2>&1)
        log "satellite.sh life ${SERIAL} exit=$?"
    fi
    json_reply true "" "$st" "$out"
    ;;

fix)
    if [ "$REQUEST_METHOD" != "POST" ]; then
        json_reply false "Use POST" ""
        exit 0
    fi
    if [ -n "$SERIAL" ]; then
        out=$(run_root "$SAT_SH" fix "$SERIAL" 2>&1)
    else
        out=$(run_root "$FIX" fix 2>&1)
    fi
    rc=$?
    log "fix ${SERIAL:-router} exit=${rc}: ${out}"
    if [ "$rc" = "0" ]; then ok=true; else ok=false; fi
    json_reply "$ok" "$out" "$(unit_status)"
    ;;

getlog)
    # The logs are written by root but are world-readable, so no root needed
    log_name="used.log"
    [ -z "$SERIAL" ] || log_name="used_${SERIAL}.log"
    out=$(tail -n 500 "${PKG_ROOT}/etc/${log_name}" 2>/dev/null)
    printf '{"success":true,"log":"%s"}\n' "$(printf '%s' "$out" | json_escape)"
    ;;

*)
    log "[ERROR] Invalid action: ${QUERY_STRING}"
    json_reply false "Invalid action" ""
    ;;
esac

exit 0
