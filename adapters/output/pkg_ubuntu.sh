#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: pkg_ubuntu.sh
# -----------------------------------------------------------------------------
# Output Adapter — Ubuntu proot-distro 패키지 매니저 (apt)
# pkg_manager.sh 포트의 Ubuntu 구현체
# 환경변수: PROOT_DISTRO=ubuntu, PROOT_USER=<username> 필요
# =============================================================================

# Termux native + proot 공통 (라이프사이클, 실행 함수)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pkg_common_proot.sh"

# -----------------------------------------------------------------------------
# proot (Ubuntu 내부) 패키지 관리
# -----------------------------------------------------------------------------

proot_pkg_install() {
    _pkg_progress_run proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt install -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold" "$@"
}

proot_pkg_install_root() {
    _pkg_progress_run proot_exec_root env DEBIAN_FRONTEND=noninteractive apt install -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold" "$@"
}

proot_pkg_update() {
    _pkg_progress_run proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt update "${PKG_APT_OPTS[@]}" || return $?
    _pkg_progress_run proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt upgrade -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold"
}

proot_pkg_update_root() {
    _pkg_progress_run proot_exec_root env DEBIAN_FRONTEND=noninteractive apt update "${PKG_APT_OPTS[@]}" || return $?
    _pkg_progress_run proot_exec_root env DEBIAN_FRONTEND=noninteractive apt upgrade -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold"
}

proot_pkg_remove() {
    proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt remove -y "$@" || return $?
    proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt autoremove -y
}

proot_pkg_is_installed() {
    local status
    status=$(proot_exec dpkg-query -W -f='${Status}' -- "$1" 2>/dev/null) || return 1
    [ "${status#* }" = 'ok installed' ]
}

proot_pkg_autoremove() {
    proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt autoremove -y || return $?
    proot_exec sudo env DEBIAN_FRONTEND=noninteractive apt autoclean -y
}

