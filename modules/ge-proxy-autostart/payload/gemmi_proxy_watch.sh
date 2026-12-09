#!/bin/sh
# Started in the background by run_gemmi.sh (ge-proxy-autostart). The proxy
# starts at boot, before the Wi-Fi station has DNS, and then serves no tiles:
# once kh.google.com resolves, restart it so it looks the tile server up again.

PATH="${PATH:+${PATH}:}/proc/boot:/bin:/sbin:/usr/sbin:/usr/bin"
PROXY=/mnt/nav/gemmi/gemmi_proxy
PROXY_LOG=/mnt/img-cache/gemmi/proxy.log
TILE_HOST=kh.google.com

: "${PROXY_START_SECONDS:=10}"
: "${DNS_WAIT_LIMIT:=1800}"
: "${DNS_RETRY_SECONDS:=10}"

proxy_found_tile_host() {
    grep -q "^\[OK\] ${TILE_HOST} -> " "${PROXY_LOG}" 2>/dev/null
}

tile_host_resolves() {
    ping -c 1 -w 3 "${TILE_HOST}" 2>&1 | grep -q "^PING .*(.*)"
}

wait_for_dns() {
    waited=0
    until tile_host_resolves; do
        if [ "${waited}" -ge "${DNS_WAIT_LIMIT}" ]; then
            echo "${TILE_HOST} did not resolve within ${DNS_WAIT_LIMIT}s; proxy left as it was"
            return 1
        fi
        sleep "${DNS_RETRY_SECONDS}"
        waited=$(( waited + DNS_RETRY_SECONDS ))
    done
    echo "${TILE_HOST} resolves (waited ${waited}s)"
}

restart_proxy() {
    slay -f gemmi_proxy >/dev/null 2>&1
    sleep 1
    "${PROXY}" > "${PROXY_LOG}" 2>&1 &
    echo "proxy restarted"
}

sleep "${PROXY_START_SECONDS}"
if proxy_found_tile_host; then
    echo "proxy already found ${TILE_HOST}; nothing to do"
    exit 0
fi
wait_for_dns || exit 1
restart_proxy
