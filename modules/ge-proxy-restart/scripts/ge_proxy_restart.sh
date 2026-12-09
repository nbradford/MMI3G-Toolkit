#!/bin/ksh
# ============================================================
# Google Earth proxy restart: once kh.google.com resolves, restarts the
# on-car gemmi_proxy so it looks the tile server up again. A proxy started
# before the internet was up uses a fallback IP that serves no tiles.
#
# If the card carries gemmi/dbRoot_custom.bin, it replaces the unit's copy
# first (the old one kept as .bak): the proxy serves that file, and a stale
# database version makes every tile request a 404. Nothing else changes.
# gemmi_final is left running (run_gemmi.sh reformats the cache partition
# after 5 restarts). A copy of the proxy's new log goes to the card.
# ============================================================

SDPATH="${1:-${0%/*}/..}"

PROXY=/mnt/nav/gemmi/gemmi_proxy
PROXY_LOG=/mnt/img-cache/gemmi/proxy.log
NAV_DEVICE=/dev/hd0t77
NAV_MOUNT=/mnt/nav
UNIT_DBROOT=/mnt/nav/gemmi/dbRoot_custom.bin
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

# "<cksum> <bytes>" of a file.
sum_of() {
    cksum < "$1" 2>/dev/null | { read -r _sum _size _rest && echo "${_sum} ${_size}"; }
}

# install_dbroot: copy the card's dbRoot over the unit's, keeping a .bak.
install_dbroot() {
    card_dbroot="${SDPATH}/gemmi/dbRoot_custom.bin"
    [ -f "${card_dbroot}" ] || return 0
    progress "installing dbRoot"
    if [ "$(sum_of "${card_dbroot}")" = "$(sum_of "${UNIT_DBROOT}")" ]; then
        echo "dbRoot already current: $(sum_of "${UNIT_DBROOT}")"
        return 0
    fi
    mount -u -o rw "${NAV_DEVICE}" "${NAV_MOUNT}" 2>/dev/null
    [ -f "${UNIT_DBROOT}.bak" ] || cp "${UNIT_DBROOT}" "${UNIT_DBROOT}.bak" || return 1
    echo "dbRoot was: $(sum_of "${UNIT_DBROOT}") (kept as .bak: $(sum_of "${UNIT_DBROOT}.bak"))"
    cp "${card_dbroot}" "${UNIT_DBROOT}" &&
        [ "$(sum_of "${UNIT_DBROOT}")" = "$(sum_of "${card_dbroot}")" ] || return 1
    echo "dbRoot now: $(sum_of "${UNIT_DBROOT}")"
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
    install_dbroot || { echo "RESULT: FAILED (dbRoot not installed; proxy left as it was)"; return; }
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
