#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: ui_terminal.sh
# -----------------------------------------------------------------------------
# Output Adapter — 터미널 텍스트 UI
# ui.sh 포트의 터미널(echo) 구현체
# =============================================================================

source "$(dirname "${BASH_SOURCE[0]}")/ui_lang.sh"

_C_GREEN='\033[0;32m'
_C_YELLOW='\033[1;33m'
_C_RED='\033[0;31m'
_C_CYAN='\033[0;36m'
_C_NC='\033[0m'

ui_info() {
    printf '%b[INFO]%b %s\n' "$_C_GREEN" "$_C_NC" "$1"
}

ui_warn() {
    printf '%b[WARN]%b %s\n' "$_C_YELLOW" "$_C_NC" "$1"
}

ui_error() {
    printf '%b[ERROR]%b %s\n' "$_C_RED" "$_C_NC" "$1" >&2
}

ui_select() {
    local title="$1"
    local prompt="$2"
    local tty="${_UI_TTY:-/dev/tty}"
    shift 2
    local options=("$@")

    {
        printf '%b=== %s ===%b\n' "$_C_CYAN" "$title" "$_C_NC"
        printf '%s\n\n' "$prompt"
        local i=1
        for opt in "${options[@]}"; do
            printf '  %d) %s\n' "$i" "$opt"
            i=$((i+1))
        done
        printf '\n'
    } >&2

    local choice=""
    while true; do
        read -r -p "$(msg "Choose" "선택") (1-${#options[@]}): " choice <"$tty" || return 1
        if [[ "$choice" =~ ^[0-9]+$ ]] && \
           [ "$choice" -ge 1 ] && \
           [ "$choice" -le "${#options[@]}" ]; then
            printf '%s\n' "${options[$((choice-1))]}"
            return 0
        fi
        echo "$(msg "Enter a valid number." "올바른 번호를 입력하세요.")" >&2
    done
}

ui_confirm() {
    local message="$1"
    local tty="${_UI_TTY:-/dev/tty}"
    local answer=""

    while true; do
        read -r -p "${message} (y/n): " answer <"$tty" || return 1
        case "$answer" in
            [Yy]) return 0 ;;
            [Nn]) return 1 ;;
            *) echo "$(msg "Enter y or n." "y 또는 n을 입력하세요.")" >&2 ;;
        esac
    done
}

ui_input() {
    local prompt="$1"
    local default="${2:-}"
    local tty="${_UI_TTY:-/dev/tty}"
    local value=""

    if [ -n "$default" ]; then
        read -r -p "${prompt} [$(msg "default" "기본값"): ${default}]: " value <"$tty" || return 1
        printf '%s\n' "${value:-$default}"
    else
        read -r -p "${prompt}: " value <"$tty" || return 1
        printf '%s\n' "$value"
    fi
}
