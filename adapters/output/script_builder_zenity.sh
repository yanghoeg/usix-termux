#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER: script_builder_zenity.sh
# -----------------------------------------------------------------------------
# Output Adapter — zenity 기반 런타임 스크립트 빌더
# script_builder.sh 포트의 zenity 구현체
# 생성되는 스크립트: startXFCE, kill_display_session, cp2menu
#
# display_emit_* 함수(display 포트)를 조립하여 런타임 스크립트 생성.
# 공유 로직(GPU/PulseAudio/로케일)은 이 파일에 인라인으로 유지.
# =============================================================================

script_build_start_xfce() {
    local output="$1"

    {
        # ── 1. Shebang + 환경 초기화 (공유) ──
        cat << 'HEADER'
#!/data/data/com.termux/files/usr/bin/bash
# shortcut 실행 시 TMPDIR 미상속 방지
TMPDIR="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"

# 바이너리를 Termux bionic으로 고정 — glibc-runner 셸(예: Claude Code)에서 실행 시
# PATH 앞의 $PREFIX/glibc/bin이 env/cp/mkdir/grep 등 coreutils를 가려, 세션 전역에
# preload되는 bionic force_gettext.so와 충돌(libdl.so 로드 실패 → 세션 미기동)하는
# 것을 방지한다. bionic $PREFIX/bin을 앞세워 coreutils가 bionic으로 해석되게 한다.
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
unset RUNNING_IN_GLIBC_RUNNER APP_PREFIX GLIBC_PREFIX
_native_path=""
IFS=: read -r -a _path_entries <<< "$PATH"
for _path_entry in "${_path_entries[@]}"; do
    case "$_path_entry" in "$PREFIX/glibc/bin"|"$PREFIX/glibc/bin/"|"") continue ;; esac
    _native_path="${_native_path:+$_native_path:}$_path_entry"
done
PATH="$PREFIX/bin:$PREFIX/bin/applets${_native_path:+:$_native_path}"
unset _native_path _path_entries _path_entry
export PATH PREFIX TMPDIR

# XDG runtime dir (dbus 요구: mode 700 user-private) — shortcut은 rc를 source하지 않음
XDG_RUNTIME_DIR="${PREFIX:-/data/data/com.termux/files/usr}/var/run/user/$(id -u)"
mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null
chmod 700 "$XDG_RUNTIME_DIR" 2>/dev/null
export XDG_RUNTIME_DIR

SESSION_STATE_DIR="$HOME/.cache/termux-xfce/session"
mkdir -p "$SESSION_STATE_DIR"
chmod 700 "$SESSION_STATE_DIR" 2>/dev/null || true

_cleanup_failed_start() {
    local rc=$?
    trap - EXIT INT TERM
    if [ "$rc" -ne 0 ] && { [ "${_X11_START_OWNED:-false}" = true ] || [ "${_ANLAND_START_OWNED:-false}" = true ]; }; then
        _kill_display_session
    fi
    # Release the startup lock even if a helper opened during setup inherited it.
    flock -u 9 2>/dev/null || true
    exit "$rc"
}
trap _cleanup_failed_start EXIT
trap 'exit 130' INT TERM

HEADER

        # ── 2. 세션 종료 함수 (display 어댑터) ──
        display_emit_kill_session

        # ── 3. 세션 중복 감지 (display 어댑터) ──
        display_emit_session_detect

        # ── 4. 디스플레이 서버 시작 (display 어댑터) ──
        # _kill_display_session + wake-lock + 서버 시작 + XDISPLAY 설정
        display_emit_server_start

        # ── 5. PulseAudio 시작 (공유) ──
        cat << 'PULSE'

_PA_PRELOAD=""
[ -f /system/lib64/libskcodec.so ] && _PA_PRELOAD="/system/lib64/libskcodec.so"

_setup_session_audio() (
    # Always manage the local daemon through its Unix socket. A terminal
    # opened in an existing desktop may have inherited the TCP client address.
    unset PULSE_SERVER
    export LD_PRELOAD="$_PA_PRELOAD"
    # 멈춘 오디오 HAL이 데스크탑 시작까지 막지 않도록 시간 제한을 둔다
    timeout 10 pulseaudio --start --exit-idle-time=-1 || return 1
    local modules id name args loaded=false
    modules=$(timeout 5 pactl list short modules) || return 1
    while IFS=$'\t' read -r id name args _; do
        [ "$name" = module-native-protocol-tcp ] || continue
        case "$args" in
            'auth-ip-acl=127.0.0.1 auth-anonymous=1')
                # Replace the listener from earlier generated launchers.
                timeout 5 pactl unload-module "$id" || return 1
                ;;
            'listen=127.0.0.1 auth-anonymous=0 auth-ip-acl=127.0.0.1')
                loaded=true
                ;;
        esac
    done <<< "$modules"
    [ "$loaded" = true ] || timeout 5 pactl load-module module-native-protocol-tcp \
        listen=127.0.0.1 auth-anonymous=0 auth-ip-acl=127.0.0.1 >/dev/null
)
_setup_session_audio || echo "WARN: 로컬 PulseAudio 연결을 시작하지 못했습니다." >&2

PULSE

        # ── 6. 한글 로케일 (공유) ──
        cat << 'LOCALE'
# 한글 로케일 — force_gettext.so가 설치되어 있으면 자동 적용
_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
if [ -f "$_PREFIX/lib/force_gettext.so" ]; then
    export LANG="ko_KR.UTF-8"
    export LANGUAGE="ko_KR:ko:en_US:en"
    export FORCE_TEXTDOMAINDIR="$_PREFIX/share/locale"
    export FALLBACK_DOMAINS="__KOREAN_FALLBACK_DOMAINS__"
    export XDG_DATA_DIRS="$_PREFIX/share${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
    QT_TRANSLATIONS_PATH="$_PREFIX/share/qt6/translations:$_PREFIX/share/qt/translations${QT_TRANSLATIONS_PATH:+:$QT_TRANSLATIONS_PATH}"
    export QT_TRANSLATIONS_PATH
    export KDE_LANG=ko QT_LOCALE_OVERRIDE=ko_KR
    case ":${LD_PRELOAD-}:" in *:"$_PREFIX/lib/force_gettext.so":*) ;; *)
      export LD_PRELOAD="$_PREFIX/lib/force_gettext.so${LD_PRELOAD:+:$LD_PRELOAD}";; esac
fi

LOCALE

        # ── 7. Selected input method ──
        cat << 'INPUT_METHOD'
if [ "${_DISPLAY_SERVER:-x11}" = x11 ]; then
    unset WAYLAND_DISPLAY
    export XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=XFCE XDG_SESSION_DESKTOP=xfce
fi
[ ! -r "$PREFIX/etc/profile.d/termux-xfce-input.sh" ] || . "$PREFIX/etc/profile.d/termux-xfce-input.sh"

INPUT_METHOD

        # ── 8. 클립보드 동기화 (display 어댑터) ──
        display_emit_clipboard_sync

        # ── 9. GPU 감지 (공유) — 환경변수 export 후 세션 시작은 display 어댑터가 상속 ──
        cat << 'GPU_ENV'

# GPU 자동 감지 → Zink(OpenGL→Vulkan)+Turnip 또는 llvmpipe 소프트웨어 폴백
if [ "${_DISPLAY_SERVER:-x11}" = x11 ]; then
GPU_MODEL=$(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null || echo "")

export PULSE_SERVER=tcp:127.0.0.1:4713
export GSK_RENDERER=cairo

unset MESA_LOADER_DRIVER_OVERRIDE LIBGL_ALWAYS_SOFTWARE TU_DEBUG ZINK_DESCRIPTORS
unset MESA_NO_ERROR MESA_GL_VERSION_OVERRIDE MESA_GLES_VERSION_OVERRIDE MESA_VK_WSI_PRESENT_MODE
_gpu_native_state=''
if [ -r "$HOME/.config/termux-xfce/gpu-native" ]; then
    IFS= read -r _gpu_native_state < "$HOME/.config/termux-xfce/gpu-native" || true
fi
if [ "$_gpu_native_state" != disabled ] && [ -n "$GPU_MODEL" ] &&
   [ -f "$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]; then
    # Adreno GPU 감지 → Zink + Turnip
    export MESA_LOADER_DRIVER_OVERRIDE=zink
    export TU_DEBUG=noconform
    export ZINK_DESCRIPTORS=lazy
    export MESA_VK_WSI_PRESENT_MODE=fifo

    # Zink present(WSI) 검증 — 일부 mesa/Turnip 버전은 Termux:X11 창에 Vulkan
    # 스왑체인을 만들지 못하거나(CreateSwapchainKHR 실패) glxinfo 자체가 비정상 종료해
    # 화면이 검게 나온다. glxinfo 종료 코드와 오류 문자열을 모두 검사해 실패하면
    # 소프트웨어(llvmpipe)로 폴백한다.
    if command -v glxinfo >/dev/null 2>&1; then
        _zink_rc=0
        _zink_err=$(DISPLAY="$XDISPLAY" timeout 15 glxinfo -B 2>&1 >/dev/null) || _zink_rc=$?
        if [ "$_zink_rc" -ne 0 ] || case "$_zink_err" in
            *"could not create swapchain"*|*"CreateSwapchainKHR failed"*) true ;;
            *) false ;;
        esac; then
            echo "WARN: Zink 렌더링/스왑체인 검증 실패(rc=${_zink_rc}) — 소프트웨어 렌더링으로 폴백합니다." >&2
            unset MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER TURNIP_KMD
            unset MESA_VK_WSI_PRESENT_MODE TU_DEBUG ZINK_DESCRIPTORS
            export LIBGL_ALWAYS_SOFTWARE=1
        fi
        unset _zink_err _zink_rc
    fi
else
    # 사용자 선택 또는 KGSL 미감지 시 llvmpipe 사용
    export LIBGL_ALWAYS_SOFTWARE=1
fi
fi # Anland configures its own KGSL environment in its session supervisor.
GPU_ENV

        # ── 10. 세션 시작 (display 어댑터) ──
        # X11: xfce4-session on $XDISPLAY / Wayland: Anland + KWin + Plasma
        display_emit_session_launch
    } > "$output"

    sed -i "s|__KOREAN_FALLBACK_DOMAINS__|${_KOREAN_FALLBACK_DOMAINS:-}|" "$output"
}

script_build_kill_display() {
    local output="$1"

    {
        cat << 'HEADER'
#!/data/data/com.termux/files/usr/bin/bash
TMPDIR="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
SESSION_STATE_DIR="$HOME/.cache/termux-xfce/session"

HEADER

        display_emit_kill_session

        cat << 'BODY'

_kds_notify() {
    echo "$1" >&2
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity >/dev/null 2>&1; then
        GSK_RENDERER=cairo zenity --info --no-markup --text="$1" 2>/dev/null || true
    fi
}

# XFCE 패널·메뉴에서 실행되면 현재 프로세스 그룹이 session.pid의 그룹(-PGID)과 같아
# 자기 자신에게 SIGTERM/SIGKILL을 보내 정리 도중 중단될 수 있다. 해당 경우에만 새 세션으로 분리한다.
if [ -z "${_KDS_DETACHED:-}" ] && [ -r "/proc/$$/stat" ] && command -v setsid >/dev/null 2>&1; then
    IFS= read -r _kds_stat < "/proc/$$/stat" || _kds_stat=""
    IFS=' ' read -ra _kds_fields <<< "${_kds_stat##*) }"
    _kds_pgid="${_kds_fields[2]:-}"
    if [ -n "$_kds_pgid" ]; then
        for _kds_pf in session anland-worker display; do
            _kds_tgt=$(_session_pidfile_target "$SESSION_STATE_DIR/$_kds_pf.pid" 2>/dev/null || true)
            if [ "$_kds_tgt" = "-$_kds_pgid" ]; then
                export _KDS_DETACHED=1
                if setsid -w true >/dev/null 2>&1; then
                    exec setsid -w "${BASH:-bash}" "$0" "$@"
                else
                    exec setsid "${BASH:-bash}" "$0" "$@"
                fi
            fi
        done
    fi
    unset _kds_stat _kds_fields _kds_pgid _kds_pf _kds_tgt
fi
trap '' HUP TERM

if pgrep -x 'apt|apt-get|dpkg|nala' > /dev/null; then
    _kds_notify "패키지 설치 중입니다. 완료 후 시도하세요."
    exit 1
fi

if [ ! -d "$SESSION_STATE_DIR" ]; then
    _kds_notify "실행 중인 세션을 찾을 수 없습니다."
    exit 0
fi
exec 9>"$SESSION_STATE_DIR/start.lock" || exit 1
flock -n 9 || {
    _kds_notify "세션을 시작하는 중입니다. 잠시 후 시도하세요."
    exit 1
}
_kill_display_session
BODY
    } > "$output"
}

script_build_cp2menu() {
    local output="$1"
    local desktop_helper="${2:-${BASH_SOURCE[0]%/*}/../../app-installer/domain/desktop.sh}"
    desktop_helper="$(cd -- "${desktop_helper%/*}" && pwd)/${desktop_helper##*/}" || return 1

    {
    printf '#!/data/data/com.termux/files/usr/bin/bash\nDESKTOP_HELPER=%q\n' "$desktop_helper"
    cat << 'EOF'
export GSK_RENDERER=cairo
_cp2menu_error() {
    echo "[ERROR] $1" >&2
    zenity --error --no-markup --text="$1" 2>/dev/null || true
}
CONFIG="$HOME/.config/termux-xfce/config"
if [ -f "$CONFIG" ]; then
    _cp2_read_cfg() {
        awk -v key="$1" '
            BEGIN { val = ""; found = 0 }
            {
                line = $0; sub(/\r$/, "", line); sub(/^[[:space:]]+/, "", line)
                if (line ~ /^#/ || line == "") next
                sub(/^export[[:space:]]+/, "", line)
                if (line !~ ("^" key "[[:space:]]*=")) next
                sub("^" key "[[:space:]]*=[[:space:]]*", "", line)
                if (line ~ /^"/) { sub(/^"/, "", line); if (match(line, /"/)) line = substr(line, 1, RSTART - 1) }
                else if (line ~ /^\x27/) { sub(/^\x27/, "", line); if (match(line, /\x27/)) line = substr(line, 1, RSTART - 1) }
                else { sub(/[[:space:]]+#.*$/, "", line); sub(/[[:space:]]+$/, "", line) }
                val = line; found = 1
            }
            END { if (found) printf "%s\n", val; else exit 1 }
        ' "$CONFIG" 2>/dev/null
    }
    if _v=$(_cp2_read_cfg PROOT_DISTRO); then
        if [[ "$_v" =~ ^[a-zA-Z0-9._-]*$ ]] && [[ "$_v" != "." ]] && [[ "$_v" != ".." ]]; then
            PROOT_DISTRO="$_v"
        else
            PROOT_DISTRO=""
        fi
    fi
    if _v=$(_cp2_read_cfg PROOT_USER); then
        [[ "$_v" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] && PROOT_USER="$_v" || PROOT_USER=""
    fi
    if [ -z "${PROOT_ROOTFS_BASE:-}" ] && _v=$(_cp2_read_cfg PROOT_ROOTFS_BASE); then
        [[ "$_v" = /* ]] && PROOT_ROOTFS_BASE="$_v"
    fi
    unset _v
    unset -f _cp2_read_cfg
fi

DISTRO="${PROOT_DISTRO:-}"
if [ -z "$DISTRO" ]; then
    _cp2menu_error 'proot 환경이 설정되지 않았습니다.'
    exit 1
fi
[ -r "$DESKTOP_HELPER" ] || DESKTOP_HELPER="$PREFIX/libexec/termux-xfce/desktop.sh"
if ! source "$DESKTOP_HELPER"; then
    _cp2menu_error "데스크톱 관리 스크립트를 읽을 수 없습니다: $DESKTOP_HELPER"
    exit 1
fi
ROOTFS_BASE="${PROOT_ROOTFS_BASE:-$PREFIX/var/lib/proot-distro}"
if [ -d "$ROOTFS_BASE/containers/$DISTRO/rootfs" ]; then
    ROOTFS="$ROOTFS_BASE/containers/$DISTRO/rootfs"
else
    ROOTFS="$ROOTFS_BASE/installed-rootfs/$DISTRO"
fi
if [ ! -d "$ROOTFS" ]; then
    _cp2menu_error "proot rootfs를 찾을 수 없습니다: $ROOTFS"
    exit 1
fi
if [ -z "${PROOT_USER:-}" ]; then
    for user_home in "$ROOTFS/home"/*/; do
        [ -d "$user_home" ] || continue
        user_home="${user_home%/}"
        [ "${user_home##*/}" != alarm ] || continue
        PROOT_USER="${user_home##*/}"
        break
    done
    PROOT_USER="${PROOT_USER:-user}"
fi

action=$(zenity --list --no-markup --title="cp2menu" --text="작업 선택:" \
    --radiolist --column="" --column="Action" \
    TRUE "Copy .desktop file" FALSE "Remove .desktop file")

[ -z "$action" ] && exit 0

if [[ "$action" == "Copy .desktop file" ]]; then
    selected=$(zenity --file-selection --title=".desktop 파일 선택" \
        --file-filter="*.desktop" \
        --filename="$ROOTFS/usr/share/applications/")
    [ -z "$selected" ] && exit 0

    filename="${selected##*/}"
    if ! desktop_import_proot_into_menu "$selected" "$ROOTFS"; then
        _cp2menu_error "복사 실패: $filename"
        exit 1
    fi
    zenity --info --no-markup --text="복사 완료: $filename" 2>/dev/null || true

elif [[ "$action" == "Remove .desktop file" ]]; then
    selected=$(zenity --file-selection --title="제거할 .desktop 선택" \
        --file-filter="*.desktop" \
        --filename="$PREFIX/share/applications/")
    [ -z "$selected" ] && exit 0

    _apps_dir=$(readlink -f -- "$PREFIX/share/applications" 2>/dev/null || printf '%s' "$PREFIX/share/applications")
    _sel_dir=$(cd -- "$(dirname -- "$selected")" 2>/dev/null && pwd -P || printf '')
    filename="${selected##*/}"
    if [ "$_sel_dir" != "$_apps_dir" ] || [[ "$filename" != *.desktop ]]; then
        _cp2menu_error "허용되지 않은 경로입니다 ($PREFIX/share/applications/*.desktop만 제거 가능): $selected"
        exit 1
    fi

    if ! rm -- "$selected"; then
        _cp2menu_error "제거 실패: $filename"
        exit 1
    fi
    zenity --info --no-markup --text="제거 완료: $filename" 2>/dev/null || true
fi
EOF
    } > "$output"
}
