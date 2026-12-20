#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# TEST: 설치기 언어 선택(ui_lang.sh, --lang), 설치 로그, 패키지 설치 진행 표시
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/framework.sh"
source "${SCRIPT_DIR}/mocks.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
UI_LANG="${REPO_ROOT}/adapters/output/ui_lang.sh"

# -----------------------------------------------------------------------------
# 언어 자동 선택
# -----------------------------------------------------------------------------
describe "ui_lang.sh — 메시지 언어 선택"

# $1=persist.sys.locale, $2=ro.product.locale, 나머지=env 할당. 선택된 언어를 출력한다.
_detect() {
    local persist="$1" product="$2"
    shift 2
    env -u INSTALL_LANG -u LC_ALL -u LC_MESSAGES -u LANG \
        _P="$persist" _R="$product" "$@" bash -c '
        getprop() {
            case "$1" in
                persist.sys.locale) printf "%s\n" "$_P" ;;
                ro.product.locale) printf "%s\n" "$_R" ;;
            esac
        }
        source "$1"
        printf "%s" "$INSTALL_LANG"' _ "$UI_LANG"
}

_test_explicit_lang_wins() {
    assert_eq en "$(_detect ko-KR ko-KR LANG=ko_KR.UTF-8 INSTALL_LANG=en)"
}
it "INSTALL_LANG이 있으면 그대로 쓴다" _test_explicit_lang_wins

_test_korean_lang_env() {
    assert_eq ko "$(_detect en-US en-US LANG=ko_KR.UTF-8)"
}
it "LANG이 한국어면 ko" _test_korean_lang_env

_test_termux_default_lang_uses_android_locale() {
    assert_eq ko "$(_detect ko-KR "" LANG=en_US.UTF-8)"
    assert_eq en "$(_detect en-US ko-KR LANG=en_US.UTF-8)"
}
it "Termux 기본 en_US는 신호로 보지 않고 Android 시스템 언어를 따른다" _test_termux_default_lang_uses_android_locale

_test_product_locale_fallback() {
    assert_eq ko "$(_detect "" ko-KR)"
    assert_eq en "$(_detect "" "")"
}
it "persist.sys.locale이 비면 ro.product.locale을 본다" _test_product_locale_fallback

_test_lc_all_precedes_lang() {
    assert_eq en "$(_detect en-US en-US LC_ALL=en_US.UTF-8 LANG=ko_KR.UTF-8)"
    assert_eq ko "$(_detect en-US en-US LC_ALL=ko_KR.UTF-8 LANG=en_US.UTF-8)"
}
it "LC_ALL이 LANG보다 먼저다" _test_lc_all_precedes_lang

_test_invalid_lang_is_detected() {
    assert_eq ko "$(_detect ko-KR "" INSTALL_LANG=kr)"
}
it "잘못된 INSTALL_LANG은 자동 선택으로 대체한다" _test_invalid_lang_is_detected

_test_msg_selects_language() {
    assert_eq "Hello" "$(INSTALL_LANG=en msg "Hello" "안녕")"
    assert_eq "안녕" "$(INSTALL_LANG=ko msg "Hello" "안녕")"
}
it "msg는 선택된 언어의 문장을 출력한다" _test_msg_selects_language

# -----------------------------------------------------------------------------
# CLI --lang
# -----------------------------------------------------------------------------
describe "cli.sh — --lang 옵션"

_cli() {
    env -u DISTRO -u USERNAME -u SKIP_PROOT -u PROOT_ONLY -u SKIP_CONKY \
        -u DISPLAY_SERVER -u PROOT_SHELL "$@"
}

_test_help_follows_lang_flag() {
    local out
    out=$(_cli bash -c 'source "$1"; source "$2"; parse_cli_args --help --lang en' _ \
        "$UI_LANG" "$REPO_ROOT/adapters/input/cli.sh")
    assert_output_contains "$out" "^Usage: bash install.sh"
    assert_output_contains "$out" "--lang <en|ko>"
    out=$(_cli bash -c 'source "$1"; source "$2"; parse_cli_args --help --lang ko' _ \
        "$UI_LANG" "$REPO_ROOT/adapters/input/cli.sh")
    assert_output_contains "$out" "^사용법: bash install.sh"
}
it "--help는 뒤에 온 --lang까지 반영한다" _test_help_follows_lang_flag

_test_invalid_lang_flag_fails() {
    local rc=0 err
    err=$(_cli INSTALL_LANG=en bash -c 'source "$1"; source "$2"; parse_cli_args --lang fr' _ \
        "$UI_LANG" "$REPO_ROOT/adapters/input/cli.sh" 2>&1) || rc=$?
    assert_eq 1 "$rc"
    assert_output_contains "$err" "--lang must be en or ko: fr"
}
it "--lang은 en/ko만 받는다" _test_invalid_lang_flag_fails

_test_lang_alone_stays_interactive() {
    local out
    out=$(_cli bash -c 'source "$1"; source "$2"; parse_cli_args --lang en
        printf "%s %s" "$INSTALL_LANG" "$INSTALL_NONINTERACTIVE"' _ \
        "$UI_LANG" "$REPO_ROOT/adapters/input/cli.sh")
    assert_eq "en false" "$out"
    out=$(_cli bash -c 'source "$1"; source "$2"; parse_cli_args --lang ko --no-proot
        printf "%s %s" "$INSTALL_LANG" "$INSTALL_NONINTERACTIVE"' _ \
        "$UI_LANG" "$REPO_ROOT/adapters/input/cli.sh")
    assert_eq "ko true" "$out"
}
it "--lang만 주면 대화형 선택을 유지한다" _test_lang_alone_stays_interactive

# -----------------------------------------------------------------------------
# 패키지 설치 진행 표시
# -----------------------------------------------------------------------------
describe "pkg_common_termux.sh — 진행 표시"

_load_progress() {
    mock_ui_adapter
    source "$REPO_ROOT/adapters/output/pkg_common_termux.sh"
}

_test_progress_off_passes_output_through() {
    _load_progress
    local out rc=0
    out=$(INSTALL_PROGRESS=false _pkg_progress_run sh -c 'echo visible; exit 3') || rc=$?
    assert_eq 3 "$rc"
    assert_eq visible "$out"
}
it "진행 표시가 꺼져 있으면 출력과 종료 코드를 그대로 둔다" _test_progress_off_passes_output_through

_test_progress_writes_log_and_tty() {
    _load_progress
    local sb out rc=0
    sb=$(make_sandbox)
    out=$(INSTALL_PROGRESS=true TERMUX_XFCE_INSTALL_LOG="$sb/install.log" \
        _PKG_PROGRESS_TTY="$sb/tty" _pkg_progress_run sh -c 'echo first; echo second') || rc=$?
    assert_eq 0 "$rc"
    assert_eq "" "$out"
    assert_file_contains "$sb/install.log" "^first$"
    assert_file_contains "$sb/install.log" "^second$"
    assert_file_exists "$sb/tty"
    cleanup_sandbox "$sb"
}
it "진행 표시 중 명령 출력은 로그에만 남고 화면에는 진행 줄만 쓴다" _test_progress_writes_log_and_tty

_test_progress_failure_shows_tail() {
    _load_progress
    local sb err rc=0
    sb=$(make_sandbox)
    err=$(INSTALL_PROGRESS=true TERMUX_XFCE_INSTALL_LOG="$sb/install.log" \
        _PKG_PROGRESS_TTY="$sb/tty" _pkg_progress_run sh -c 'echo "E: boom"; exit 4' 2>&1) || rc=$?
    assert_eq 4 "$rc"
    assert_output_contains "$err" "E: boom"
    assert_file_contains "$sb/install.log" "E: boom"
    cleanup_sandbox "$sb"
}
it "실패하면 종료 코드를 돌려주고 마지막 출력을 보여 준다" _test_progress_failure_shows_tail

_test_progress_warns_once_on_stall() {
    _load_progress
    local sb
    sb=$(make_sandbox)
    reset_ui_output
    INSTALL_PROGRESS=true TERMUX_XFCE_INSTALL_LOG="$sb/install.log" \
        _PKG_PROGRESS_TTY="$sb/tty" _PKG_PROGRESS_STALL=1 _pkg_progress_run sleep 3
    assert_eq 1 "${#UI_OUTPUT[@]}"
    assert_output_contains "${UI_OUTPUT[0]}" "^WARN: 5분 동안 출력이 없습니다"
    cleanup_sandbox "$sb"
}
it "출력이 멈추면 한 번만 경고한다" _test_progress_warns_once_on_stall

_test_pkg_install_uses_retry_options() {
    _load_progress
    pkg() { printf '%s\n' "$*"; }
    local out
    out=$(INSTALL_PROGRESS=false pkg_install foo)
    assert_output_contains "$out" "^install -y -o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confold foo$"
}
it "pkg_install은 재시도·타임아웃·잠금 대기 옵션을 넘긴다" _test_pkg_install_uses_retry_options

# -----------------------------------------------------------------------------
# install.sh — 언어와 설치 로그 (setup_*는 훅으로 대체)
# -----------------------------------------------------------------------------
describe "install.sh — 언어와 설치 로그"

_write_ux_hook() {
    cat > "$1" << 'HOOK_EOF'
for _fn in setup_termux_base setup_xfce_packages setup_xfce_theme setup_xfce_fonts \
    setup_xfce_wallpaper setup_xfce_fancybash setup_xfce_autostart setup_termux_shortcuts \
    display_setup_apk display_preflight display_setup_runtime setup_termux_api_apk \
    setup_termux_float_apk setup_termux_widget setup_termux_boot_apk; do
    eval "${_fn}() { :; }"
done
unset _fn
termux-setup-storage() { :; }
termux-reload-settings() { :; }
sleep() { :; }
HOOK_EOF
}

# 설치 로그는 비동기로 기록되므로 마지막 줄이 들어올 때까지 잠시 기다린다
_wait_for_log() {
    local log="$1" pattern="$2"
    for _ in $(seq 1 50); do
        grep -q -- "$pattern" "$log" 2>/dev/null && return 0
        command sleep 0.1
    done
    return 1
}

_run_ux_install() {
    local sb="$1"
    shift
    mkdir -p "$sb/home" "$sb/usr"
    _write_ux_hook "$sb/hook.sh"
    env -u TERMUX_XFCE_INSTALL_LOG HOME="$sb/home" PREFIX="$sb/usr" _INSTALL_HOOK="$sb/hook.sh" "$@" \
        bash "$REPO_ROOT/install.sh" --no-proot --display x11 2>&1
}

_test_install_english_and_log() {
    local sb out log
    sb=$(make_sandbox)
    out=$(_run_ux_install "$sb" INSTALL_LANG=en)
    log="$sb/home/termux-xfce-install.log"
    assert_output_contains "$out" "Termux base setup ==="
    assert_output_contains "$out" "Installation complete!"
    assert_output_contains "$out" "issues/new/choose"
    _wait_for_log "$log" "Installation complete!" || {
        echo "[ASSERT] log did not receive the completion message" >&2
        cat "$log" >&2
        return 1
    }
    assert_file_contains "$log" "^# usix-termux install log"
    assert_file_contains "$log" "^# options: distro=none .* display=x11 .* lang=en$"
    assert_file_not_contains "$log" $'\e'
    cleanup_sandbox "$sb"
}
it "INSTALL_LANG=en이면 영어로 안내하고 색 코드 없는 설치 로그를 남긴다" _test_install_english_and_log

_test_install_korean() {
    local sb out
    sb=$(make_sandbox)
    out=$(_run_ux_install "$sb" INSTALL_LANG=ko)
    assert_output_contains "$out" "Termux 기본 환경 설정 ==="
    assert_output_contains "$out" "설치가 완료되었습니다!"
    assert_output_contains "$out" "설치 로그: $sb/home/termux-xfce-install.log"
    cleanup_sandbox "$sb"
}
it "INSTALL_LANG=ko이면 한국어로 안내한다" _test_install_korean

_test_install_log_can_be_disabled() {
    local sb out
    sb=$(make_sandbox)
    mkdir -p "$sb/home" "$sb/usr"
    _write_ux_hook "$sb/hook.sh"
    out=$(HOME="$sb/home" PREFIX="$sb/usr" _INSTALL_HOOK="$sb/hook.sh" INSTALL_LANG=en \
        TERMUX_XFCE_INSTALL_LOG="" bash "$REPO_ROOT/install.sh" --no-proot --display x11 2>&1)
    assert_output_contains "$out" "Installation complete!"
    if grep -q "Install log:" <<< "$out"; then
        echo "[ASSERT] completion message mentions a disabled log" >&2
        return 1
    fi
    [ ! -e "$sb/home/termux-xfce-install.log" ] || {
        echo "[ASSERT] log file created although disabled" >&2
        return 1
    }
    cleanup_sandbox "$sb"
}
it "TERMUX_XFCE_INSTALL_LOG를 비우면 로그를 남기지 않는다" _test_install_log_can_be_disabled

print_results
