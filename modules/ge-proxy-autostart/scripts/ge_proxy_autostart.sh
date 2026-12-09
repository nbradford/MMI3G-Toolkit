#!/bin/ksh
# ============================================================
# Google Earth proxy autostart: installs gemmi_proxy_watch.sh beside the
# on-car proxy and starts it from run_gemmi.sh, so a proxy started at boot
# before the internet was up restarts once kh.google.com resolves.
# The first run_gemmi.sh it changes is kept as run_gemmi.sh.pre-autostart.
# The watcher also starts at once, for the proxy running now.
#
# Remove: put an empty file ge-proxy-autostart/REMOVE on the card.
# ============================================================

SDPATH="${1:-${0%/*}/..}"
CARD_DIR="${SDPATH}/ge-proxy-autostart"

GEMMI=/mnt/nav/gemmi
PROXY="${GEMMI}/gemmi_proxy"
RUN_GEMMI="${GEMMI}/run_gemmi.sh"
RUN_GEMMI_BACKUP="${GEMMI}/run_gemmi.sh.pre-autostart"
WATCHER="${GEMMI}/gemmi_proxy_watch.sh"
WATCH_LOG=/mnt/img-cache/gemmi/proxy_watch.log
NAV_DEVICE=/dev/hd0t77
NAV_MOUNT=/mnt/nav
HOOK_MARK="ge-proxy-autostart"
: "${WATCH_SHELL:=/bin/sh}"

# "<cksum> <bytes>" of a file.
sum_of() {
    cksum < "$1" 2>/dev/null | { read -r _sum _size _rest && echo "${_sum} ${_size}"; }
}

has_hook() {
    grep -q "${HOOK_MARK}" "${RUN_GEMMI}" 2>/dev/null
}

hook_lines() {
    echo "# ${HOOK_MARK}: restart gemmi_proxy once DNS works"
    echo "${WATCH_SHELL} ${WATCHER} > ${WATCH_LOG} 2>&1 & # ${HOOK_MARK}"
}

install_watcher() {
    cp "${CARD_DIR}/gemmi_proxy_watch.sh" "${WATCHER}" &&
        [ "$(sum_of "${WATCHER}")" = "$(sum_of "${CARD_DIR}/gemmi_proxy_watch.sh")" ] || return 1
    chmod +x "${WATCHER}"
    echo "watcher installed: $(sum_of "${WATCHER}")"
}

add_hook() {
    if has_hook; then
        echo "run_gemmi.sh already starts the watcher"
        return 0
    fi
    [ -f "${RUN_GEMMI_BACKUP}" ] || cp "${RUN_GEMMI}" "${RUN_GEMMI_BACKUP}" || return 1
    echo "run_gemmi.sh was: $(sum_of "${RUN_GEMMI}") (kept as .pre-autostart: $(sum_of "${RUN_GEMMI_BACKUP}"))"
    { hook_lines; cat "${RUN_GEMMI}"; } > "${RUN_GEMMI}.tmp" &&
        mv "${RUN_GEMMI}.tmp" "${RUN_GEMMI}" && chmod +x "${RUN_GEMMI}" && has_hook || return 1
    echo "run_gemmi.sh now: $(sum_of "${RUN_GEMMI}")"
}

remove_hook() {
    has_hook || return 0
    grep -v "${HOOK_MARK}" "${RUN_GEMMI}" > "${RUN_GEMMI}.tmp" &&
        mv "${RUN_GEMMI}.tmp" "${RUN_GEMMI}" && chmod +x "${RUN_GEMMI}" && ! has_hook || return 1
    echo "run_gemmi.sh now: $(sum_of "${RUN_GEMMI}")"
}

install() {
    [ -f "${CARD_DIR}/gemmi_proxy_watch.sh" ] || { echo "RESULT: FAILED (the card has no gemmi_proxy_watch.sh)"; return; }
    install_watcher || { echo "RESULT: FAILED (watcher copy incomplete; run_gemmi.sh left as it was)"; return; }
    add_hook || { echo "RESULT: FAILED (run_gemmi.sh not changed)"; return; }
    "${WATCH_SHELL}" "${WATCHER}" > "${WATCH_LOG}" 2>&1 &
    echo "watcher started for the running proxy"
    echo "RESULT: OK"
}

remove() {
    remove_hook || { echo "RESULT: FAILED (run_gemmi.sh still starts the watcher)"; return; }
    rm -f "${WATCHER}"
    echo "watcher removed"
    echo "RESULT: OK"
}

write_report() {
    echo "# MMI3G-Toolkit Google Earth proxy autostart"
    echo "unit clock: $(date 2>/dev/null)"
    if [ ! -x "${PROXY}" ] || [ ! -f "${RUN_GEMMI}" ]; then
        echo "RESULT: FAILED (${PROXY} is not installed; run google-earth first)"
        return
    fi
    mount -u -o rw "${NAV_DEVICE}" "${NAV_MOUNT}" 2>/dev/null
    if [ -f "${CARD_DIR}/REMOVE" ]; then
        remove
    else
        install
    fi
}

mkdir "${SDPATH}/var" 2>/dev/null
REPORT="${SDPATH}/var/ge-proxy-autostart.log"
write_report > "${REPORT}" 2>&1
sed -e 's/^/[ge-proxy-autostart] /' "${REPORT}" 2>/dev/null
grep -q '^RESULT: OK$' "${REPORT}"
