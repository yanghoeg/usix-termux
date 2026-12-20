#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: pkg_arch.sh
# -----------------------------------------------------------------------------
# Output Adapter — Arch Linux proot-distro 패키지 매니저 (pacman)
# pkg_manager.sh 포트의 Arch Linux 구현체
# 환경변수: PROOT_DISTRO=archlinux, PROOT_USER=<username> 필요
# =============================================================================

# Termux native + proot 공통 (라이프사이클, 실행 함수)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pkg_common_proot.sh"

# -----------------------------------------------------------------------------
# proot (Arch Linux 내부) 패키지 관리
# -----------------------------------------------------------------------------

proot_pkg_install() {
    _pkg_progress_run proot_exec sudo pacman -S --noconfirm --needed "$@"
}

proot_pkg_install_root() {
    _pkg_progress_run proot_exec_root pacman -S --noconfirm --needed "$@"
}

proot_pkg_update() {
    _pkg_progress_run proot_exec sudo pacman -Syu --noconfirm
}

proot_pkg_update_root() {
    _pkg_progress_run proot_exec_root pacman -Syu --noconfirm
}

proot_pkg_remove() {
    proot_exec sudo pacman -Rs --noconfirm "$@"
}

proot_pkg_is_installed() {
    proot_exec pacman -Q "$1" > /dev/null 2>&1
}

proot_pkg_autoremove() {
    # Arch: 고아 패키지 제거
    proot_exec sudo bash -c '
        pacman -Qq >/dev/null || exit $?
        orphans=$(pacman -Qtdq) || {
            status=$?
            [ "$status" -eq 1 ] && [ -z "$orphans" ] || exit "$status"
        }
        if [ -n "$orphans" ]; then
            mapfile -t targets <<< "$orphans"
            pacman -Rns --noconfirm -- "${targets[@]}" || exit $?
        fi
    ' || return $?
    # 캐시 정리
    proot_exec sudo pacman -Sc --noconfirm
}
