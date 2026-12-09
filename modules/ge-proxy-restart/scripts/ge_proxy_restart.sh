#!/bin/ksh
# ============================================================
# Google Earth proxy restart: once kh.google.com resolves, restarts the
# on-car gemmi_proxy so it looks the tile server up again. A proxy started
# before the internet was up uses a fallback IP that serves no tiles.
#
# Changes no files on the unit: the proxy rewrites its own log in
# img-cache. gemmi_final is left running (run_gemmi.sh reformats the
# cache partition after 5 restarts). A copy of the new log goes to the card.
# ============================================================

SDPATH="${1:-${0%/*}/..}"

PROXY=/mnt/nav/gemmi/gemmi_proxy
PROXY_LOG=/mnt/img-cache/gemmi/proxy.log
TILE_HOST=kh.google.com

: "${DNS_WAIT_LIMIT:=180}"
: "${DNS_RETRY_SECONDS:=5}"
: "${PROXY_SETTLE_SECONDS:=5}"

# The card's status screen line (run.sh sets FORGE_PROGRESS).
progress() {
    [ -n "${FORGE_PROGRESS:-}" ] || return 0
    echo "${FORGE_MOD_RANGE:+${FORGE_MOD_RANGE} }GE proxy: $*" > "${FORGE_PROGRESS}" 2>/dev/null
    return 0
}

tile_host_resolves() {
    ping -c 1 -w 3 "${TILE_HOST}" 2>&1 | grep -q "^PING .*(.*)"
}

wait_for_dns() {
    progress "waiting for ${TILE_HOST}"
    waited=0
    until tile_host_resolves; do
        if [ "${waited}" -ge "${DNS_WAIT_LIMIT}" ]; then
            echo "${TILE_HOST} did not resolve within ${DNS_WAIT_LIMIT}s (is the station up?)"
            return 1
        fi
        sleep "${DNS_RETRY_SECONDS}"
        waited=$(( waited + DNS_RETRY_SECONDS ))
    done
    echo "${TILE_HOST} resolves (waited ${waited}s)"
}

restart_proxy() {
    progress "restarting the proxy"
    slay -f gemmi_proxy >/dev/null 2>&1
    sleep 1
    "${PROXY}" > "${PROXY_LOG}" 2>&1 &
    sleep "${PROXY_SETTLE_SECONDS}"
    echo "--- new proxy log"
    cat "${PROXY_LOG}" 2>&1
}

write_report() {
    echo "# MMI3G-Toolkit Google Earth proxy restart"
    echo "unit clock: $(date 2>/dev/null)"
    if [ ! -x "${PROXY}" ]; then
        echo "RESULT: FAILED (${PROXY} is not installed; run google-earth first)"
        return
    fi
    wait_for_dns || { echo "RESULT: FAILED (no DNS; proxy left as it was)"; return; }
    restart_proxy
    if grep -q "^\[OK\] ${TILE_HOST} -> " "${PROXY_LOG}" 2>/dev/null; then
        echo "RESULT: OK"
    else
        echo "RESULT: FAILED (the proxy did not resolve ${TILE_HOST})"
    fi
}

mkdir "${SDPATH}/var" 2>/dev/null
REPORT="${SDPATH}/var/ge-proxy-restart.log"
write_report > "${REPORT}" 2>&1
sed -e 's/^/[ge-proxy-restart] /' "${REPORT}" 2>/dev/null
grep -q '^RESULT: OK$' "${REPORT}"
