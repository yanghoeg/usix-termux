#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: adapters/input/interactive.sh
# -----------------------------------------------------------------------------
# Input Adapter — 대화형 입력 (터미널 select)
# PROOT_DISTRO, PROOT_USER 등이 비어있을 때 사용자에게 물어봄
# =============================================================================

# 다이얼로그 취소(Cancel/ESC) 처리 — zenity/yad의 ui_select·ui_input은 취소 시 return 1
# (adapters/output/ui_zenity.sh, ui_yad.sh). set -e 하에서 이를 방치하면 install.sh의
# EXIT 트랩이 "[ERROR] 설치 실패"를 출력해 사용자가 실제 오류로 오인한다.
# 여기서 취소를 명시적으로 잡아 안내 메시지를 보여주고, install.sh 트랩이 예외 처리하는
# 130(SIGINT 관례)으로 종료해 실패 메시지가 뜨지 않게 한다.
_interactive_cancel() {
    ui_info "$(msg "Installation cancelled." "설치를 취소했습니다.")"
    exit 130
}

resolve_interactive_inputs() {
    # proot 설치 여부
    if [ "${SKIP_PROOT:-false}" = "false" ] && [ -z "${PROOT_DISTRO:-}" ]; then
        local distro_choice none_choice=""
        if [ "${PROOT_ONLY:-false}" = "true" ]; then
            distro_choice=$(ui_select \
                "$(msg "Choose a proot distro" "proot-distro 선택")" \
                "$(msg "Choose a Linux environment to install (--proot-only):" "설치할 Linux 환경을 선택하세요 (--proot-only):")" \
                "ubuntu" \
                "archlinux") || _interactive_cancel
        else
            none_choice=$(msg "none (Termux native only)" "없음 (Termux native만)")
            distro_choice=$(ui_select \
                "$(msg "Choose a proot distro" "proot-distro 선택")" \
                "$(msg "Choose a Linux environment to install (Termux native XFCE is always installed):" "설치할 Linux 환경을 선택하세요 (Termux native XFCE는 항상 설치됩니다):")" \
                "ubuntu" \
                "archlinux" \
                "$none_choice") || _interactive_cancel
        fi

        if [ -n "$none_choice" ] && [ "$distro_choice" = "$none_choice" ]; then
            SKIP_PROOT=true
            PROOT_DISTRO=""
            PROOT_USER=""
        else
            PROOT_DISTRO="$distro_choice"
        fi
        export PROOT_DISTRO SKIP_PROOT PROOT_USER
    fi

    # proot를 실제로 설치할 때만 사용자 이름을 묻는다.
    if [ "${SKIP_PROOT:-false}" != "true" ] && [ -z "${PROOT_USER:-}" ]; then
        PROOT_USER=$(ui_input "$(msg "Enter a user name (id)" "사용자 이름(id)을 입력하세요")" "user") || _interactive_cancel
        export PROOT_USER
    fi

    # 디스플레이 서버 — CLI/환경변수 미지정 시 대화형 선택, 기본 x11
    # (stdout이 터미널일 때만 프롬프트 → curl|bash·터미널에선 묻고, 테스트/파이프에선 기본값)
    # Anland/KWin native Wayland는 ARM64 Adreno 기기에서 실험적으로 지원한다.
    if [ -z "${DISPLAY_SERVER:-}" ]; then
        if [ "${INSTALL_NONINTERACTIVE:-false}" != true ] && [ -t 1 ]; then
            local display_choice
            display_choice=$(ui_select \
                "$(msg "Choose a display server" "디스플레이 서버 선택")" \
                "$(msg "Choose a display server and desktop:" "디스플레이 서버와 데스크탑을 선택하세요:")" \
                "$(msg "x11 (termux-x11 + XFCE — recommended default)" "x11 (termux-x11 + XFCE — 기본 권장)")" \
                "$(msg "wayland (Anland + KDE Plasma — not usable yet, see docs/wayland-anland.md)" "wayland (Anland + KDE Plasma — 실사용 불가, docs/wayland-anland.md 참고)")") || _interactive_cancel

            case "$display_choice" in
                wayland*) DISPLAY_SERVER="wayland" ;;
                *)        DISPLAY_SERVER="x11" ;;
            esac
        fi
        DISPLAY_SERVER="${DISPLAY_SERVER:-x11}"
        export DISPLAY_SERVER
    fi

    if declare -F validate_install_inputs >/dev/null 2>&1; then
        validate_install_inputs true
    fi
}
