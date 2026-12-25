#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# ADAPTER (공통): pkg_common_termux.sh
# -----------------------------------------------------------------------------
# Termux native 패키지 관리 — 모든 pkg_*.sh 어댑터가 source하는 공통 구현체
# pkg_manager.sh 포트의 Termux native 계약 구현
# =============================================================================

# Termux `pkg` 래퍼는 mirror가 선택돼 있지 않으면 매 호출마다 미러 자동 테스트를
# 강제한다. 느리거나 고지연인 네트워크에서는 이 테스트가 전부 타임아웃되어 "bad"로
# 처리되고, sources.list에 유효 미러가 있어도 설치가 "None of the mirrors are
# accessible"로 중단된다. sources.list의 기존(기본) 미러를 신뢰하고 자동 테스트를
# 건너뛴다 — sources.list에 미러가 없으면 `pkg`가 알아서 정상 선택 로직으로 fallback.
export TERMUX_PKG_NO_MIRROR_SELECT=1

# 멈춘 미러가 설치를 무한정 붙잡지 않도록 다운로드는 재시도·타임아웃하고,
# 다른 세션의 apt/dpkg가 잠금을 쥐고 있으면 바로 실패하지 않고 기다린다.
PKG_APT_OPTS=(
    -o Acquire::Retries=3
    -o Acquire::http::Timeout=30
    -o Acquire::https::Timeout=30
    -o DPkg::Lock::Timeout=300
)

# 긴 명령의 진행 표시. install.sh가 터미널에서 실행될 때만 INSTALL_PROGRESS=true와
# TERMUX_XFCE_INSTALL_LOG를 설정한다. 그 밖(테스트, App Installer)에서는 그대로 실행한다.
# 명령 출력은 설치 로그에만 쌓고, 터미널에는 경과 시간과 마지막 출력 줄 한 줄을 갱신한다.
# 5분 동안 출력이 없으면 한 번 경고하고, 실패하면 마지막 20줄을 보여 준다.
# _PKG_PROGRESS_TTY·_PKG_PROGRESS_STALL은 테스트용 주입점이다.
_pkg_tmp_base() {
    local base="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"
    if [ -z "$base" ] || [ ! -d "$base" ]; then
        base="/tmp"
    fi
    printf '%s' "$base"
}

_pkg_kill_tree() {
    local p="$1" sig="${2:-TERM}" c
    [ -n "$p" ] || return 0
    for c in $(pgrep -P "$p" 2>/dev/null || true); do
        _pkg_kill_tree "$c" "$sig"
    done
    kill "-$sig" "$p" 2>/dev/null || true
}

_pkg_progress_run() {
    local log="${TERMUX_XFCE_INSTALL_LOG:-}" tty="${_PKG_PROGRESS_TTY:-/dev/tty}"
    local stall="${_PKG_PROGRESS_STALL:-300}"
    if [ "${INSTALL_PROGRESS:-false}" != true ] || [ -z "$log" ] ||
       ! { : >>"$tty"; } 2>/dev/null; then
        "$@"
        return
    fi
    local out pid rc=0 start size last_size=-1 last_change elapsed line warned=false
    local prev_int prev_term interrupted_sig="" tmp_base
    tmp_base=$(_pkg_tmp_base)
    out=$(mktemp "$tmp_base/pkg-progress.XXXXXX") || { "$@"; return; }
    prev_int=$(trap -p INT || true)
    prev_term=$(trap -p TERM || true)
    INSTALL_PROGRESS=false "$@" >"$out" 2>&1 &
    pid=$!
    trap 'interrupted_sig=INT; _pkg_kill_tree "$pid" TERM' INT
    trap 'interrupted_sig=TERM; _pkg_kill_tree "$pid" TERM' TERM
    start=$SECONDS
    last_change=$SECONDS
    while [ -z "$interrupted_sig" ] && kill -0 "$pid" 2>/dev/null; do
        size=$(wc -c <"$out" 2>/dev/null) || size=0
        if [ "$size" != "$last_size" ]; then
            last_size=$size
            last_change=$SECONDS
        fi
        elapsed=$((SECONDS - start))
        line=$(tail -c 400 "$out" 2>/dev/null | tr '\r' '\n' |
            sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' -e '/^[[:space:]]*$/d' | tail -n 1 | cut -c 1-60) || line=""
        printf '\r\033[K    [%d:%02d] %s' $((elapsed / 60)) $((elapsed % 60)) "$line" >"$tty" 2>/dev/null || true
        if [ "$warned" = false ] && [ $((SECONDS - last_change)) -ge "$stall" ]; then
            warned=true
            printf '\r\033[K' >"$tty" 2>/dev/null || true
            ui_warn "$(msg "No output for 5 minutes. Check the network and keep Termux in the foreground; if it never moves, press Ctrl+C and rerun — installed packages are skipped." "5분 동안 출력이 없습니다. 네트워크를 확인하고 Termux를 화면에 띄워 두세요. 계속 멈춰 있으면 Ctrl+C 후 다시 실행하세요 — 설치된 패키지는 건너뜁니다.")"
        fi
        sleep 1 || true
    done
    if [ -n "$interrupted_sig" ]; then
        local _wait_i=0
        while kill -0 "$pid" 2>/dev/null && [ "$_wait_i" -lt 20 ]; do
            command sleep 0.1 2>/dev/null || break
            _wait_i=$((_wait_i + 1))
        done
        kill -0 "$pid" 2>/dev/null && _pkg_kill_tree "$pid" KILL
    fi
    wait "$pid" 2>/dev/null || rc=$?
    if [ -n "$prev_int" ]; then eval "$prev_int"; else trap - INT; fi
    if [ -n "$prev_term" ]; then eval "$prev_term"; else trap - TERM; fi
    printf '\r\033[K' >"$tty" 2>/dev/null || true
    cat "$out" >>"$log" 2>/dev/null || true
    if [ -z "$interrupted_sig" ] && [ "$rc" -ne 0 ]; then
        tail -n 20 "$out" >&2 || true
    fi
    rm -f "$out"
    case "$interrupted_sig" in
        INT)  return 130 ;;
        TERM) return 143 ;;
    esac
    return "$rc"
}

pkg_update() {
    # 일부 미러 fetch 실패(exit 100)는 캐시된 인덱스로 계속 진행 가능 — 관대 처리.
    # Why: tur.kcubeterm.com 등 외부 미러 동기화 지연이 전체 설치를 중단시키는 일을 방지.
    # LC_ALL=C로 고정하여 한국어 로케일 세션에서도 영문 진단 문자열 매칭이 동작하게 한다.
    local tmplog exit_code pipefail_was_enabled=false tmp_base
    tmp_base=$(_pkg_tmp_base)
    tmplog=$(mktemp "$tmp_base/pkg-update.XXXXXX") || return 1
    if shopt -qo pipefail; then
        pipefail_was_enabled=true
    fi
    set +o pipefail
    LC_ALL=C pkg update -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold" 2>&1 | tee "$tmplog"
    exit_code=${PIPESTATUS[0]}
    if [ "$pipefail_was_enabled" = true ]; then
        set -o pipefail
    fi
    if [ $exit_code -ne 0 ]; then
        if grep -q "Some index files failed to download" "$tmplog" && \
           ! grep -qE "Could not get lock|Unable to lock|dpkg was interrupted" "$tmplog"; then
            echo "[WARN] pkg_update: $(msg "some mirrors failed to sync — continuing with cached indexes" "일부 미러 동기화 실패 — 캐시된 인덱스로 계속 진행")" >&2
            rm -f "$tmplog"
            return 0
        fi
    fi
    rm -f "$tmplog"
    return $exit_code
}

pkg_upgrade() {
    _pkg_progress_run pkg upgrade -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold"
}

pkg_install() {
    _pkg_progress_run pkg install -y "${PKG_APT_OPTS[@]}" -o Dpkg::Options::="--force-confold" "$@"
}

pkg_remove() {
    pkg uninstall -y "$@"
}

pkg_is_installed() {
    local status
    status=$(dpkg-query -W -f='${Status}' -- "$1" 2>/dev/null) || return 1
    [ "${status#* }" = 'ok installed' ]
}

pkg_autoremove() {
    apt autoremove -y || return $?
    apt autoclean -y
}

# URL의 .deb를 native에 설치. dpkg가 의존성 부족으로 non-zero를 반환하면
# apt로 복구하되, 복구 실패 시 설치 성공으로 보고하지 않는다.
# $2(expected_sha256, 선택)가 주어지면 dpkg -i 전에 무결성을 검증하고,
# 불일치 시 dpkg를 실행하지 않고 return 1 (GitHub Releases .deb 위변조 방지).
pkg_install_deb_url() {
    local url="$1"
    local expected_sha256="${2:-}"
    local work deb package version architecture installed expected tmp_base
    tmp_base=$(_pkg_tmp_base)
    work=$(mktemp -d "$tmp_base/termux-deb.XXXXXX") || return 1
    deb="$work/package.deb"

    wget -q "$url" -O "$deb" || { rm -rf "$work"; return 1; }

    if [ -n "$expected_sha256" ]; then
        local actual_sha256
        actual_sha256=$(sha256sum "$deb") || { rm -rf "$work"; return 1; }
        actual_sha256=${actual_sha256%% *}
        if [ "$actual_sha256" != "$expected_sha256" ]; then
            echo "[ERROR] $(basename "$deb") $(msg "sha256 mismatch (expected: ${expected_sha256}, actual: ${actual_sha256}) — installation stopped" "sha256 불일치 (기대: ${expected_sha256}, 실제: ${actual_sha256}) — 설치 중단")" >&2
            rm -rf "$work"
            return 1
        fi
    fi

    package=$(dpkg-deb -f "$deb" Package) &&
        version=$(dpkg-deb -f "$deb" Version) &&
        architecture=$(dpkg-deb -f "$deb" Architecture) || {
        rm -rf "$work"
        return 1
    }
    if [ -z "$package" ] || [ -z "$version" ] || [ -z "$architecture" ]; then
        rm -rf "$work"
        return 1
    fi

    if ! dpkg -i --force-overwrite "$deb" 2>/dev/null; then
        if ! apt --fix-broken install -y 2>/dev/null; then
            rm -rf "$work"
            return 1
        fi
    fi
    expected=$(printf 'ok installed\t%s\t%s' "$version" "$architecture")
    installed=$(dpkg-query -W -f='${Status}\t${Version}\t${Architecture}' "$package" 2>/dev/null) || installed=""
    if [ "${installed#* }" != "$expected" ]; then
        echo "[ERROR] ${package} ${version} (${architecture}) $(msg "install state check failed" "설치 상태 확인 실패")" >&2
        rm -rf "$work"
        return 1
    fi
    rm -rf "$work"
}
