#!/data/data/com.termux/files/usr/bin/bash
# =============================================================================
# DOMAIN: locale_ko.sh
# -----------------------------------------------------------------------------
# Termux bionic libc는 setlocale(LC_MESSAGES,…)을 지원하지 않아
# "XFCE 설정 → 언어 선택"식 접근이 불가. 대신 다음 3-레이어로 강제 한글화:
#   (1) glibc용 .mo 카탈로그를 $PREFIX/share/locale에 배치
#   (2) force_gettext.so (LD_PRELOAD) — gettext/GTK 심볼 후킹
#   (3) startXFCE 및 로그인 셸 — 같은 로케일 환경으로 세션 시작
# =============================================================================

# FALLBACK_DOMAINS — force_gettext.so가 후킹할 gettext 도메인 목록
# setup_korean_rc (termux_env.sh), script_builder_zenity.sh에서도 참조
if [[ ! -v _KOREAN_FALLBACK_DOMAINS ]]; then
readonly _KOREAN_FALLBACK_DOMAINS="\
mousepad xfce4-terminal thunar ristretto \
gtk30 glib20 gdk-pixbuf libxfce4ui-2 libxfce4util exo garcon \
xfce4-session xfce4-settings xfce4-panel xfdesktop xfconf vte-2.91 \
gtksourceview-5 gtksourceview-4 gimp20 gimp30 gimp20-std-plugins \
gimp30-plugins gegl-0.4 babl inkscape \
vlc kdenlive kxmlgui6 kwidgetsaddons6 kconfigwidgets6 kcoreaddons6 \
kitemviews6 kiconthemes6 kio6 sonnet6 knewstuff6 ktextwidgets6 \
knotifications6 kservice6 solid6 kguiaddons6 kcolorscheme6"
fi

# 옵트인: app-installer 또는 KOREAN_LOCALE_ZIP 환경변수로 호출
setup_korean_locale_native() {
    local locale_zip="${KOREAN_LOCALE_ZIP:-}"

    if [ -z "$locale_zip" ] || [ ! -f "$locale_zip" ]; then
        ui_error "$(msg "Set KOREAN_LOCALE_ZIP to the path of the Korean translation catalog ZIP." "KOREAN_LOCALE_ZIP에 한글 번역 카탈로그 ZIP 경로를 지정하세요.")"
        return 1
    fi

    ui_info "$(msg "Korean locale — deploying glibc .mo catalogs" "한글 로케일 — glibc .mo 카탈로그 배치")"
    _deploy_locale_catalogs "$locale_zip" || return 1

    ui_info "$(msg "Korean locale — building force_gettext.so" "한글 로케일 — force_gettext.so 빌드")"
    _build_force_gettext || return 1

    ui_info "$(msg "Korean locale — creating the startxfce4-ko wrapper" "한글 로케일 — startxfce4-ko 래퍼 생성")"
    _install_startxfce4_ko_wrapper || return 1

    ui_info "$(msg "Korean locale — adding environment variables to RC files" "한글 로케일 — RC 파일에 환경변수 영구 등록")"
    setup_korean_rc || return 1

    ui_info "$(msg "Korean locale — registering the DBus environment propagation autostart entry" "한글 로케일 — DBus 환경 전파 autostart 등록")"
    _install_dbus_propagate_autostart
}

# -----------------------------------------------------------------------------
# Private
# -----------------------------------------------------------------------------

_deploy_locale_catalogs() {
    local zip="$1"
    local dest="$PREFIX/share/locale"
    # A linked catalog tree is replaced at its target so the link itself stays.
    if [ -L "$dest" ]; then
        dest=$(readlink -f -- "$dest") || return 1
    fi

    local zip_hash=""
    if zip_hash=$(sha256sum "$zip" 2>/dev/null); then
        zip_hash=${zip_hash%% *}
    fi

    # 멱등성: 동일 ZIP 해시 마커가 이미 배치돼 있으면 스킵 (새 ZIP 해시가 다르면 재설치 허용).
    # 해시 마커가 아직 없는 레거시 설치에서 해시를 구할 수 없는 경로로 호출된 경우에만 구형 개수 가드를 유지한다.
    if [ -d "$dest/ko/LC_MESSAGES" ]; then
        if [ -n "$zip_hash" ] && [ -r "$dest/ko/.catalog-zip.sha256" ] &&
           [ "$(cat "$dest/ko/.catalog-zip.sha256" 2>/dev/null)" = "$zip_hash" ]; then
            return 0
        elif [ -z "$zip_hash" ] && [ ! -e "$dest/ko/.catalog-zip.sha256" ] &&
             [ "$(find "$dest/ko/LC_MESSAGES" -maxdepth 1 -name '*.mo' 2>/dev/null | wc -l)" -ge 100 ]; then
            return 0
        fi
    fi

    # 압축 해제를 임시 디렉토리에서 먼저 시도 — 실패 시 기존 locale을 건드리지 않는다
    local tmp; tmp=$(mktemp -d "${TMPDIR:-/tmp}/locale_ko.XXXXXX") || return 1
    if ! unzip -o -q "$zip" -d "$tmp"; then
        rm -rf "$tmp"
        ui_error "$(msg "Failed to extract the Korean locale catalogs" "한글 로케일 카탈로그 압축 해제 실패")"
        return 1
    fi
    local -a mo_files=()
    local _mo
    for _mo in "$tmp"/ko/LC_MESSAGES/*.mo; do
        [ -f "$_mo" ] && [ ! -L "$_mo" ] || continue
        mo_files+=("$_mo")
    done
    if [ "${#mo_files[@]}" -eq 0 ]; then
        rm -rf "$tmp"
        ui_error "$(msg "The ZIP has no Korean catalogs in ko/LC_MESSAGES/*.mo." "ZIP에 ko/LC_MESSAGES/*.mo 한글 카탈로그가 없습니다.")"
        return 1
    fi

    # Finish both copies beside the destination before touching the active tree.
    # Existing catalogs are retained even on the first Korean locale deployment.
    # Only regular ko/LC_MESSAGES/*.mo files are copied (ignoring symlinks or stray paths).
    mkdir -p "${dest%/*}" || { rm -rf "$tmp"; return 1; }
    local stage previous="" keep_previous=false _copy_ok=true
    stage=$(mktemp -d "${dest}.stage.XXXXXX") || { rm -rf "$tmp"; return 1; }
    if { [ -d "$dest" ] && ! cp -a "$dest"/. "$stage"/; } ||
       ! mkdir -p "$stage/ko/LC_MESSAGES"; then
        _copy_ok=false
    else
        for _mo in "${mo_files[@]}"; do
            if ! cp -p "$_mo" "$stage/ko/LC_MESSAGES/"; then
                _copy_ok=false
                break
            fi
        done
    fi
    if [ "$_copy_ok" != true ]; then
        rm -rf "$stage" "$tmp"
        ui_error "$(msg "Failed to deploy the Korean locale catalogs — keeping the existing catalogs." "한글 로케일 카탈로그 배치 실패 — 기존 카탈로그를 보존합니다.")"
        return 1
    fi
    if [ -n "$zip_hash" ]; then
        printf '%s\n' "$zip_hash" > "$stage/ko/.catalog-zip.sha256" || { rm -rf "$stage" "$tmp"; return 1; }
    fi
    if [ -d "$dest" ]; then
        chmod --reference="$dest" "$stage" || { rm -rf "$stage" "$tmp"; return 1; }
        if ! compgen -G "${dest}.bak.*" > /dev/null 2>&1; then
            previous=$(mktemp -d "${dest}.bak.$(date +%s).XXXXXX") || {
                rm -rf "$stage" "$tmp"; return 1;
            }
            keep_previous=true
        else
            previous=$(mktemp -d "${dest}.previous.XXXXXX") || {
                rm -rf "$stage" "$tmp"; return 1;
            }
        fi
        mv -T "$dest" "$previous" || {
            rm -rf "$stage" "$previous" "$tmp"; return 1;
        }
    else
        chmod 755 "$stage" || { rm -rf "$stage" "$tmp"; return 1; }
    fi

    # All renames stay on one filesystem. Restore the previous tree if publishing
    # the completed stage fails; an older permanent backup remains untouched.
    if ! mv -T "$stage" "$dest"; then
        if [ -n "$previous" ] && ! mv -T "$previous" "$dest"; then
            ui_error "$(msg "Failed to restore the Korean catalogs — backup of the existing catalogs: $previous" "한글 카탈로그 복원 실패 — 기존 카탈로그 백업: $previous")"
            rm -rf "$stage" "$tmp"
            return 1
        fi
        rm -rf "$stage" "$tmp"
        ui_error "$(msg "Failed to deploy the Korean locale catalogs — restored the existing catalogs." "한글 로케일 카탈로그 배치 실패 — 기존 카탈로그를 복원했습니다.")"
        return 1
    fi
    [ -z "$previous" ] || [ "$keep_previous" = true ] || rm -rf "$previous"
    rm -rf "$tmp"
    return 0
}

# --no-compiler-install: clang이 없으면 설치하지 않고 실패한다 (기본 설치 재실행용).
_build_force_gettext() {
    local src="${SCRIPT_DIR}/assets/force_gettext.c"
    local dst="$PREFIX/lib/force_gettext.so"
    local source_hash

    if [ ! -f "$src" ]; then
        ui_error "$(msg "force_gettext.c not found: $src" "force_gettext.c를 찾을 수 없습니다: $src")"
        return 1
    fi
    source_hash=$(sha256sum "$src") || return 1
    source_hash=${source_hash%% *}
    if [ -s "$dst" ] && [ -r "${dst}.sha256" ] && \
       [ "$(cat "${dst}.sha256")" = "$source_hash" ]; then
        return 0
    fi
    if ! command -v clang >/dev/null 2>&1; then
        [ "${1:-}" != --no-compiler-install ] || return 1
        pkg_install clang || return 1
    fi

    local built
    built=$(mktemp "${dst}.XXXXXX") || return 1
    clang -shared -fPIC -O2 -o "$built" "$src" -ldl || {
        rm -f "$built"
        ui_error "$(msg "Failed to build force_gettext.so" "force_gettext.so 빌드 실패")"
        return 1
    }
    [ -s "$built" ] || { rm -f "$built"; return 1; }
    chmod 755 "$built" && mv -f "$built" "$dst" || { rm -f "$built"; return 1; }
    printf '%s\n' "$source_hash" > "${dst}.sha256"
}

# Keep the old command as a forwarding entry point; session setup has one owner.
_install_startxfce4_ko_wrapper() {
    local wrapper="$HOME/bin/startxfce4-ko"
    mkdir -p "${wrapper%/*}" || return 1
    cat > "$wrapper" << 'EOF' || return 1
#!/data/data/com.termux/files/usr/bin/bash
exec startXFCE "$@"
EOF
    chmod +x "$wrapper"
}

_install_dbus_propagate_autostart() {
    local dest="$HOME/.config/autostart/00-env-dbus-propagate.desktop"
    [ -f "$dest" ] && return 0

    mkdir -p "$HOME/.config/autostart" || return 1
    cat > "$dest" << 'EOF'
[Desktop Entry]
NotShowIn=KDE;
Type=Application
Name=Env & DBus propagate
Exec=dbus-update-activation-environment DISPLAY WAYLAND_DISPLAY XAUTHORITY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_DESKTOP XDG_RUNTIME_DIR XDG_DATA_DIRS XDG_CONFIG_HOME LANG LANGUAGE KDE_LANG QT_LOCALE_OVERRIDE FORCE_TEXTDOMAINDIR FALLBACK_DOMAINS QT_TRANSLATIONS_PATH GTK_IM_MODULE QT_IM_MODULE XMODIFIERS PULSE_SERVER GSK_RENDERER LD_PRELOAD PATH
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
}
