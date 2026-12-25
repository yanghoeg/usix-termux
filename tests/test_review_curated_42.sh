#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# Regression suite for curated P0/P1/P2 parent review fixes
# =============================================================================

_CURATED_ROOT="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"
source "$_CURATED_ROOT/tests/framework.sh"
source "$_CURATED_ROOT/tests/mocks.sh"

_curated_setup() {
    local sb="$1"
    setup_fs_sandbox "$sb"
    mock_ui_adapter
    mock_pkg_adapter
    export SCRIPT_DIR="$_CURATED_ROOT"
    source "$_CURATED_ROOT/domain/packages.sh"
    source "$_CURATED_ROOT/adapters/output/display_x11.sh"
    source "$_CURATED_ROOT/adapters/output/script_builder_zenity.sh"
    source "$_CURATED_ROOT/domain/termux_env.sh"
    source "$_CURATED_ROOT/domain/proot_env.sh"
}

describe "curated review fixes — config parser & injection defense (P1-4)"

_test_config_parser_handles_comments_and_blocks_injection() {
    local sb; sb=$(make_sandbox); _curated_setup "$sb"
    local cfg="$HOME/.config/termux-xfce/config"
    cat > "$cfg" <<'CFG'
# comment line
export PROOT_DISTRO=ubuntu # inline comment
PROOT_USER="alice"
PROOT_SHELL='zsh'
PRUN_RUNTIME=chroot-ng # runtime comment
MALICIOUS=$(touch "$HOME/pwned-by-config")
PROOT_USER="$(touch "$HOME/pwned-user")"
PROOT_USER=bob # final valid override
CFG
    local slice="$sb/cfg-slice.sh"
    awk '/^_cfg_file=/ { active=1 } active { print } /^unset _cfg_target _cfg_staged$/ { exit }' \
        "$_CURATED_ROOT/install.sh" > "$slice"
    PROOT_ONLY=true PROOT_DISTRO=ubuntu PROOT_USER=bob DISPLAY_SERVER=x11 ARCH=aarch64 \
        bash -euo pipefail "$slice"
    [ ! -e "$HOME/pwned-by-config" ]
    [ ! -e "$HOME/pwned-user" ]
    assert_file_contains "$cfg" '^PROOT_DISTRO="ubuntu"$'
    assert_file_contains "$cfg" '^PROOT_USER="bob"$'
    assert_file_contains "$cfg" '^PROOT_SHELL="zsh"$'
    assert_file_contains "$cfg" '^PRUN_RUNTIME="chroot-ng"$'

    # prun must also parse config without executing shell substitutions
    printf 'PROOT_DISTRO="$(touch %s/pwned-prun)"\n' "$HOME" > "$cfg"
    _setup_prun
    if bash "$PREFIX/bin/prun" true >/dev/null 2>&1; then
        cleanup_sandbox "$sb"
        return 1
    fi
    [ ! -e "$HOME/pwned-prun" ]
    cleanup_sandbox "$sb"
}
it "install.sh and prun parse config values with comments/exports and never execute code" \
    _test_config_parser_handles_comments_and_blocks_injection

describe "curated review fixes — locale LANG policy (P1-1)"

_test_locale_only_sets_ko_when_lang_is_ko() {
    local sb; sb=$(make_sandbox); _curated_setup "$sb"
    touch "$PREFIX/etc/bash.bashrc" "$HOME/.zshrc"

    INSTALL_LANG=en _setup_locale
    assert_file_not_contains "$PREFIX/etc/bash.bashrc" 'LANG=ko_KR.UTF-8'
    assert_file_not_contains "$HOME/.zshrc" 'LANG=ko_KR.UTF-8'

    INSTALL_LANG=ko _setup_locale
    assert_file_contains "$PREFIX/etc/bash.bashrc" '^export LANG=ko_KR\.UTF-8$'
    assert_file_contains "$HOME/.zshrc" '^export LANG=ko_KR\.UTF-8$'

    # Switching back to --lang en removes the managed ko_KR.UTF-8 block while preserving user settings
    printf 'export KEEP_ME=1\n' >> "$PREFIX/etc/bash.bashrc"
    INSTALL_LANG=en _setup_locale
    assert_file_not_contains "$PREFIX/etc/bash.bashrc" 'LANG=ko_KR.UTF-8'
    assert_file_contains "$PREFIX/etc/bash.bashrc" '^export KEEP_ME=1$'
    cleanup_sandbox "$sb"
}
it "_setup_locale exports ko_KR.UTF-8 only under INSTALL_LANG=ko and cleans up on INSTALL_LANG=en" \
    _test_locale_only_sets_ko_when_lang_is_ko

describe "curated review fixes — reserved usernames & runit wake-lock guard (P1-9, P2-10)"

_test_cli_rejects_reserved_usernames() {
    local user rc
    for user in root alarm; do
        rc=0
        (
            unset DISTRO USERNAME SKIP_PROOT PROOT_ONLY SKIP_CONKY DISPLAY_SERVER PROOT_SHELL
            source "$_CURATED_ROOT/adapters/input/cli.sh"
            parse_cli_args --distro ubuntu --user "$user"
        ) >/dev/null 2>&1 || rc=$?
        assert_nonzero "$rc" "reserved username '$user' must be rejected"
    done
}
it "CLI rejects reserved usernames root and alarm" _test_cli_rejects_reserved_usernames

_test_wake_lock_respects_active_runit_services() {
    local sb; sb=$(make_sandbox); _curated_setup "$sb"
    local frag
    frag=$(display_emit_kill_session)
    # Test _has_active_runit_services directly from emitted fragment
    local helper="$sb/wake_helper.sh"
    awk '/^_has_active_runit_services\(\)/,/^\}/' <<< "$frag" > "$helper"
    source "$helper"

    if _has_active_runit_services; then
        cleanup_sandbox "$sb"; return 1
    fi
    mkdir -p "$PREFIX/var/service/sshd"
    printf '#!/bin/sh\nexit 0\n' > "$PREFIX/var/service/sshd/run"
    chmod +x "$PREFIX/var/service/sshd/run"
    _has_active_runit_services
    touch "$PREFIX/var/service/sshd/down"
    if _has_active_runit_services; then
        cleanup_sandbox "$sb"; return 1
    fi
    cleanup_sandbox "$sb"
}
it "_has_active_runit_services detects active runit services and honors 'down' files" \
    _test_wake_lock_respects_active_runit_services

describe "curated review fixes — clipboard sync consecutive copies & empty guard (P0-09)"

_test_clipboard_consecutive_and_empty_and_dead_x11() {
    local sb; sb=$(make_sandbox); _curated_setup "$sb"
    _setup_clipboard_sync
    export CB_STATE="$sb/cb"
    mkdir -p "$CB_STATE"
    printf 'A' > "$CB_STATE/android"
    printf 'A' > "$CB_STATE/x11"

    sleep() {
        CB_ITER=$(( ${CB_ITER:-0} + 1 ))
        case "$CB_ITER" in
            1) printf 'B' > "$CB_STATE/android" ;;
            2) printf 'C' > "$CB_STATE/android" ;;
            3) : > "$CB_STATE/android" ;; # empty Android clipboard must NOT overwrite X11 'C'
            *) exit 0 ;;
        esac
    }
    termux-clipboard-get() { cat "$CB_STATE/android"; }
    termux-clipboard-set() {
        printf 'set-android\n' >> "$CB_STATE/trace"
        cat > "$CB_STATE/android"
    }
    xclip() {
        case "${!#}" in
            -o) cat "$CB_STATE/x11" ;;
            -i) cat > "$CB_STATE/x11" ;;
        esac
    }
    export -f sleep termux-clipboard-get termux-clipboard-set xclip
    bash "$PREFIX/bin/termux-clipboard-sync"
    assert_eq "C" "$(cat "$CB_STATE/x11")"
    [ ! -e "$CB_STATE/trace" ]

    # Dead X11 server exits cleanly after 3 consecutive xdotool failures
    : > "$CB_STATE/dead-sleeps"
    sleep() {
        printf 'tick\n' >> "$CB_STATE/dead-sleeps"
        local n
        n=$(wc -l < "$CB_STATE/dead-sleeps" | tr -d '[:space:]')
        [ "$n" -le 10 ] || exit 99
    }
    xdotool() { return 1; }
    xclip() { return 1; }
    export -f sleep xdotool xclip
    bash "$PREFIX/bin/termux-clipboard-sync"
    assert_eq "3" "$(wc -l < "$CB_STATE/dead-sleeps" | tr -d '[:space:]')"
    cleanup_sandbox "$sb"
}
it "clipboard sync preserves consecutive Android copies, ignores empty Android reads, and exits on dead X11" \
    _test_clipboard_consecutive_and_empty_and_dead_x11

print_results
