#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: ui_lang.sh
# -----------------------------------------------------------------------------
# 설치기 메시지 언어 — 모든 UI 어댑터(ui_terminal/ui_zenity/ui_yad)가 공유한다.
# INSTALL_LANG(en|ko, CLI --lang)이 있으면 그대로 쓰고, 없으면 LC_ALL/LC_MESSAGES/
# LANG 중 처음 설정된 값이나 Android 시스템 언어가 한국어일 때 ko, 그 밖에는 en.
# Termux 기본 LANG은 en_US라 영어는 신호로 보지 않고 Android 설정을 확인한다.
# =============================================================================

ui_detect_lang() {
    local v
    for v in "${LC_ALL:-}" "${LC_MESSAGES:-}" "${LANG:-}"; do
        [ -n "$v" ] || continue
        case "$v" in ko*) echo ko; return 0 ;; esac
        break
    done
    v=$(getprop persist.sys.locale 2>/dev/null) || v=""
    [ -n "$v" ] || v=$(getprop ro.product.locale 2>/dev/null) || v=""
    case "$v" in ko*) echo ko ;; *) echo en ;; esac
}

# msg <english> <korean> — 선택된 언어의 문장을 출력한다
msg() {
    if [ "${INSTALL_LANG:-}" = ko ]; then
        printf '%s' "$2"
    else
        printf '%s' "$1"
    fi
}

case "${INSTALL_LANG:-}" in
    en|ko) ;;
    *) INSTALL_LANG=$(ui_detect_lang) ;;
esac
export INSTALL_LANG
