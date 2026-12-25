#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: ui_zenity.sh
# -----------------------------------------------------------------------------
# Output Adapter — Zenity GUI UI (XFCE 환경에서 사용)
# ui.sh 포트의 zenity 구현체
# DISPLAY=:1.0 환경에서만 동작
# =============================================================================

source "$(dirname "${BASH_SOURCE[0]}")/ui_lang.sh"

ui_info() {
    if [ "${UI_NONBLOCKING_LOG:-false}" = true ]; then
        printf '[INFO] %s\n' "$1"
        return 0
    fi
    zenity --info --no-markup \
        --title="Termux XFCE Installer" \
        --text="$1" \
        --width=400 2>/dev/null \
    || printf '[INFO] %s\n' "$1"  # zenity 실패 시 터미널 fallback
}

ui_warn() {
    if [ "${UI_NONBLOCKING_LOG:-false}" = true ]; then
        printf '[WARN] %s\n' "$1"
        return 0
    fi
    zenity --warning --no-markup \
        --title="$(msg "Warning" "경고")" \
        --text="$1" \
        --width=400 2>/dev/null \
    || printf '[WARN] %s\n' "$1"
}

ui_error() {
    if [ "${UI_NONBLOCKING_LOG:-false}" = true ]; then
        printf '[ERROR] %s\n' "$1" >&2
        return 0
    fi
    zenity --error --no-markup \
        --title="$(msg "Error" "오류")" \
        --text="$1" \
        --width=400 2>/dev/null \
    || printf '[ERROR] %s\n' "$1" >&2
}

ui_select() {
    local title="$1"
    local prompt="$2"
    shift 2
    local options=("$@")

    local zenity_args=()
    local first=TRUE
    for opt in "${options[@]}"; do
        zenity_args+=("$first" "$opt")
        first=FALSE
    done

    local result
    result=$(zenity --list --radiolist --no-markup \
        --title="$title" \
        --text="$prompt" \
        --column="$(msg "Select" "선택")" --column="$(msg "Item" "항목")" \
        --width=500 --height=400 \
        -- "${zenity_args[@]}" 2>/dev/null) || return 1

    printf '%s\n' "$result"
}

ui_confirm() {
    local message="$1"
    zenity --question --no-markup \
        --title="$(msg "Confirm" "확인")" \
        --text="$message" \
        --width=400 2>/dev/null
}

ui_input() {
    local prompt="$1"
    local default="${2:-}"

    zenity --entry --no-markup \
        --title="$(msg "Input" "입력")" \
        --text="$prompt" \
        --entry-text="$default" \
        --width=400 2>/dev/null
}
