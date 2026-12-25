# usix-termux

<div align="center">

[한국어](README.ko.md) &nbsp;|&nbsp; **[English](README.md)**

[![Android](https://img.shields.io/badge/Android-Termux-3DDC84?logo=android)](https://termux.dev)
[![Arch](https://img.shields.io/badge/Arch-aarch64-0070C0)](https://github.com/yanghoeg/usix-termux)
[![License](https://img.shields.io/badge/License-MIT-yellow)](LICENSE)
[![shellcheck](https://github.com/yanghoeg/usix-termux/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/yanghoeg/usix-termux/actions/workflows/shellcheck.yml)

**Turn a Snapdragon (Adreno) Android phone into a GPU-accelerated Linux workstation —
Termux-native XFCE, plus optional Ubuntu or Arch containers with GPU drivers (verified on Ubuntu).**

<img src="assets/desktop.png" alt="Termux XFCE desktop running on Galaxy Fold6" width="720">

</div>

---

Bash installer for the **XFCE desktop environment** on Termux for Android. No root.
Derived from [phoenixbyrd/Termux_XFCE](https://github.com/phoenixbyrd/Termux_XFCE).

## Quick start

**1. Install Termux** from [GitHub or F-Droid](https://github.com/termux/termux-app#installation),
not Google Play. The installer downloads Termux:X11 itself (with GitHub Termux, also
Termux:API, Float, Widget and Boot; F-Droid Termux gets their F-Droid pages), and you
confirm each APK in Android's installation dialog. With GitHub Termux it picks the
Termux:X11 build that keeps big CPU cores while the desktop is shown
([details](#ptrace-free-runtime-and-host-info-bridge)).

**2. Run the installer in Termux** and answer the prompts (distro, proot username,
display backend):

```bash
curl -sL https://raw.githubusercontent.com/yanghoeg/usix-termux/main/install.sh | bash
```

**3. Start the desktop:**

```bash
startXFCE
```

`startXFCE` opens the Termux:X11 app with the desktop. For GPU acceleration, install
`gpu_native` (and `gpu_proot` for container apps) from `app-installer` afterwards; see
[GPU Acceleration](#gpu-acceleration).

If something goes wrong, see [Troubleshooting](#troubleshooting). The full installer output
is in `~/termux-xfce-install.log`.

## Will it work on my phone?

- **arm64 (`aarch64`) Android** is the primary target. On other architectures the
  installer only warns; they are untested.
- **Qualcomm Snapdragon (Adreno GPU)** gets hardware acceleration: Zink + Turnip on the
  native desktop, and Turnip/Freedreno KGSL drivers inside the container.
- **Other GPUs** (Mali, Xclipse, …) run the desktop with software rendering. `startXFCE`
  falls back automatically when it finds no Adreno GPU.
- The Wayland backend (experimental) requires Adreno/KGSL.

Check the GPU in Termux before installing:

```bash
cat /sys/class/kgsl/kgsl-3d0/gpu_model   # e.g. Adreno750v2; no output = no Adreno/KGSL
```

### Tested devices

| Device | SoC | GPU |
|---|---|---|
| Galaxy Z Fold6 (SM-F956N) | Snapdragon 8 Gen 3 | Adreno 750 |
| Galaxy Tab S9 Ultra | Snapdragon 8 Gen 2 | Adreno 740 |

**Ran it on something else?** [Add your device](https://github.com/yanghoeg/usix-termux/issues/new?template=device_report.yml) —
a short report helps the next person.

## How is this different?

| | **usix-termux** | Typical proot desktop setups | Native-only installers |
|---|---|---|---|
| Desktop runs as | Native Termux XFCE; Ubuntu/Arch container optional | A distro inside proot | Native Termux packages |
| Display | Termux:X11 | Usually VNC | Termux:X11 |
| GPU on the desktop | Zink + Turnip on Adreno, software fallback | Usually software rendering | Usually Zink + Turnip on Adreno |
| GPU inside the Ubuntu/Arch container | KGSL Turnip (Vulkan) + Zink; on Ubuntu, Freedreno KGSL OpenGL (~10× Zink, [benchmarks](#benchmarks)). Verified on device with Ubuntu; Arch is untested | Usually software rendering | No container, or software rendering in it |
| Container runtime | proot-distro, or ptrace-free [chroot-ng](#ptrace-free-runtime-and-host-info-bridge) | proot | — |
| Extra apps | [App Installer](#app-installer): version-pinned, SHA-256-verified downloads — Claude Code, Codex CLI, Antigravity CLI, llama.cpp, Wine (Box64 or Hangover), LibreOffice, VS Code, … | Manual | Varies |
| htop / btop | [Host Info Bridge](#ptrace-free-runtime-and-host-info-bridge) supplies the CPU and network data Android blocks | Usually static or missing CPU/network data | Usually missing CPU/network data |
| Korean | IME (fcitx5 / nimf) and UI localization | Varies | Varies |

## Benchmarks

Measured on a Galaxy Z Fold6 (SM-F956N, Adreno 750).

**OpenGL in the Ubuntu container** — glmark2, on screen through Termux:X11
(higher is better):

| OpenGL driver | glmark2 |
|---|---|
| Freedreno KGSL (`gpu_proot`, pinned lfdevs Mesa) | 1251–1300 |
| Zink on Turnip | 110 |

**Container runtime** (lower is better for times, higher for vkmark):

| Measurement | proot-distro | chroot-ng | Native |
|---|---|---|---|
| `prun true` | 0.6–0.9 s | 0.15 s | — |
| `find /usr` (Ubuntu) | 4–15 s | 0.6 s | — |
| vkmark (headless, xMeM-patched Turnip) | 501 | 4252 | 4004 |

The vkmark runs are headless: on this device's Termux:X11 the patched Turnip cannot create
an X11 swapchain, so on-screen Vulkan uses Turnip 24.2.6 (see the
[known limits](#ptrace-free-runtime-and-host-info-bridge)). With the Termux:X11 sharedUid
build, an 8-thread sysbench in the container goes from 4809 to 19576 events/s.

## Features

- **Termux native first** — XFCE and Firefox run in Termux; Ubuntu / Arch proot is optional
- **Optional proot** — Ubuntu / Arch Linux / none
- **Repeatable setup** — installed packages are skipped where possible; managed launchers and settings are refreshed
- **Optional GPU acceleration** — install the drivers with App Installer; the X11 launcher selects Zink + Turnip when available and falls back to software rendering
- **Optional ptrace-free container runtime** — chroot-ng runtime and an Android Host Info Bridge, implemented after the glibc rootfs runtime design by 흡혈귀왕 on meeco.kr ([details](#ptrace-free-runtime-and-host-info-bridge))
- **Termux API integration** — Android clipboard sync, battery monitor, brightness/volume control
- **zsh + Powerlevel10k** — set as default shell with autosuggestions & syntax-highlighting
- **English or Korean installer** — messages follow the system language, or `--lang en|ko`

## Installation

Run in **Android Termux**, with ARM64 (`aarch64`) as the primary target. With no
options, the installer asks for a distro, a proot username when needed, and a display
backend. The default backend is Termux:X11 + XFCE. On Android 17 / One UI 9, see
[Troubleshooting](#troubleshooting) if Android refuses to install a Termux APK.

```bash
# Download, clone the repository and start interactive setup
curl -sL https://raw.githubusercontent.com/yanghoeg/usix-termux/main/install.sh | bash
```

For a checkout you can also inspect and rerun:

```bash
git clone --recurse-submodules https://github.com/yanghoeg/usix-termux.git
cd usix-termux
bash install.sh
```

An existing clone needs `git submodule update --init --recursive` before installation.
The `app-installer` submodule supplies shared helpers even for native-only setup.
Keep the checkout: the installed `app-installer` command points to it. The one-liner
uses `~/.termux-xfce-installer`.

```bash
# Scripted examples: replace desktop with your proot username
bash install.sh --distro ubuntu --user desktop
bash install.sh --distro archlinux --user desktop
bash install.sh --no-proot
bash install.sh --distro archlinux --user desktop --proot-only
bash install.sh --distro ubuntu --user desktop --no-conky
bash install.sh --distro ubuntu --user desktop --lang en

# Equivalent environment variables
DISTRO=ubuntu USERNAME=desktop bash install.sh
```

| Option | Environment variable | Description |
|--------|----------------------|-------------|
| `--distro`, `-d` | `DISTRO=ubuntu` or `archlinux` | proot distro |
| `--user`, `-u` | `USERNAME=desktop` | proot username |
| `--no-proot` | `SKIP_PROOT=true` | Skip proot setup |
| `--proot-only` | `PROOT_ONLY=true` | Configure proot without reinstalling the native desktop |
| `--no-conky` | `SKIP_CONKY=true` | Disable Conky autostart to save battery |
| `--display` | `DISPLAY_SERVER=x11` or `wayland` | `x11`: XFCE; `wayland`: experimental KDE Plasma |
| `--lang` | `INSTALL_LANG=en` or `ko` | Installer message language (default: detected, see below) |
| — | `PROOT_SHELL=bash` or `zsh` | Interactive proot shell; new configs default to `bash`. Install `zsh` in the container before selecting it |
| `--help`, `-h` | — | Show help |

CLI options override their environment equivalents. Missing distro/user values can
still prompt; supplying flags alone does not guarantee unattended execution.
Usernames must match `[a-z_][a-z0-9_-]{0,31}` (`root` and `alarm` are reserved and
rejected). `--no-proot` cannot be combined with `--proot-only`, `--distro`, or
`--user`.

**Language.** Without `--lang` or `INSTALL_LANG`, the installer uses Korean when
`LC_ALL`/`LC_MESSAGES`/`LANG` starts with `ko` or the Android system language
(`getprop persist.sys.locale`, falling back to `ro.product.locale`) is Korean, and
English otherwise. This covers the messages printed by `install.sh`, its prompts and
`--help`, and `LANG=ko_KR.UTF-8` is exported in Termux shell RC files only when the
resolved installer language is Korean (`--lang en` leaves English locale defaults).
App Installer and the generated runtime commands (`startXFCE` dialogs, `prun` errors)
are still in Korean for now.

**Log and progress.** Every `install.sh` run writes its full output to
`~/termux-xfce-install.log` (set `TERMUX_XFCE_INSTALL_LOG=""` to disable), overwriting
the previous run's log. Each package shows its elapsed time while it installs, and a
warning appears if there is no output for 5 minutes. Termux apt calls retry transient
download failures and time out stalled mirrors.

Settings are saved in `~/.config/termux-xfce/config` (mode 600). A `--proot-only` run
preserves the saved display backend and selects the newly configured distro/user for
`prun` and App Installer. An explicit `PROOT_SHELL` overrides the saved shell.
`--no-proot` skips container setup and selects native-only operation by clearing the
saved `PROOT_DISTRO` and `PROOT_USER`. Existing containers remain on disk. To select
one again, rerun with its distro and user, using `--proot-only` if the native desktop
does not need updating.

Conky runs inside proot, so while it is running the container stays up and
`termux-xfce-hostinfo` keeps waking every second. `--no-conky` adds `Hidden=true` to
`~/.config/autostart/conky.desktop`; it also works when rerunning on an existing
install. To turn Conky back on, enable it under XFCE Settings → Session and Startup →
Application Autostart, or delete that line.

**Wayland is experimental.** `--display wayland` adds Anland/KWin + KDE Plasma; XFCE
remains installed for X11. This path requires ARM64 Adreno/KGSL hardware. The recorded
Plasma popup and Xwayland failures have not been cleared by device validation of this
installer. Upstream now requires a patched LayerShellQt package that this installer
does not explicitly install. See the [Anland guide](docs/wayland-anland.md) for
[pinned dependencies](docs/wayland-anland.md#pinned-dependencies), APK selection,
and [known blockers](docs/wayland-anland.md#known-blockers).

GPU packages, Korean input and other optional components are managed through App
Installer. Downloaded APKs still require confirmation in Android's installation dialog.

## Usage

```bash
startXFCE             # Start the backend selected at installation: XFCE or Plasma
ubuntu                # Enter Ubuntu proot, if installed
archlinux             # Enter Arch Linux proot, if installed
prun libreoffice      # Run a command in the configured proot distro
PRUN_RUNTIME=chroot-ng prun libreoffice  # Run without ptrace (after installing App Installer `chroot_ng`)
cp2menu               # Import proot .desktop launchers into the native menu
app-installer         # Extra-app GUI
screenshot            # Full screenshot of the current desktop
screenshot region     # Also accepts: full, window
kill_display_session  # Stop the desktop and display server
```

The selected backend also has a `startXFCE-x11` or `startXFCE-wayland` launcher.
Only the launcher for the backend being installed is generated. Run GUI commands
from a terminal in that desktop so they inherit its `DISPLAY`/`WAYLAND_DISPLAY`.
Screenshots use `xfce4-screenshooter` on X11 and `spectacle` on Wayland.

## GPU Acceleration

GPU acceleration is optional. Install `gpu_native` from App Installer for Termux:X11.
`startXFCE` selects Zink + Turnip when it finds both an Adreno GPU and the installed
Turnip ICD; missing support or a detected Zink swapchain failure selects software
rendering. Driver installation does not guarantee acceleration on every Adreno
model. The launcher owns these settings,
and they are not forced into every shell. `GSK_RENDERER=cairo` remains the
GTK4 compatibility setting for the X11 session.

Removing `gpu_native` in App Installer disables X11 acceleration on the next
XFCE start and keeps the Mesa and Vulkan packages shared with other apps.

For container apps, install `gpu_proot` separately. Distro Turnip builds support only
desktop DRM (msm), so it adds the KGSL Turnip driver from Termux's glibc repository
(pinned version and SHA-256) to the container, keeps the distro's Mesa for Zink, and
enables Zink only after `vulkaninfo` detects Turnip on KGSL. The native Bionic ICD
is not loaded into the container. On Ubuntu 24.04, 25.10 and 26.04 it also places a
pinned [lfdevs](https://github.com/lfdevs/mesa-for-android-container) Mesa build in
`/opt/termux-xfce-mesa`, leaving the distro's Mesa files untouched, and uses its
Freedreno KGSL OpenGL driver instead of Zink. On-screen OpenGL is about ten times faster
([benchmarks](#benchmarks)).
It is enabled only after a display-free EGL check finds the Freedreno renderer; otherwise
OpenGL stays on Zink. Removing `gpu_proot` clears both current and old
installer GPU overrides. Restart running apps after changing this setting.

```bash
gpu-info          # Show the GPU model
glxinfo -B        # Check the renderer from a terminal inside the desktop
hud glxgears      # FPS overlay in the current graphical session
```

Wayland uses the separate Anland/KWin runtime described in
[the Wayland guide](docs/wayland-anland.md).

## ptrace-free Runtime and Host Info Bridge

This was implemented after the "glibc rootfs Linux runtime" work published by 흡혈귀왕 on
meeco.kr. That work covers [ptrace-free execution](https://meeco.kr/mini/41529519), an
[Android Host Info Bridge with an app checklist](https://meeco.kr/ITplus/41603434), and
Turnip/Zink GPU. The original is not published, so the same structure was built here from open
components.

| Part | Implementation in this repository |
|---|---|
| ptrace-free execution | With `PRUN_RUNTIME=chroot-ng` (env or config), `prun` runs the same proot-distro rootfs through [chroot-ng](https://github.com/sylirre/fake-chroot-ng) (Apache-2.0), built from source by the App Installer item `chroot_ng`. Root tasks such as package installs stay with proot-distro. |
| Android Host Info Bridge | `termux-xfce-hostinfo` rebuilds the blocked `/proc/stat`, `uptime` and `loadavg` from per-core cpuidle and `sysinfo`, and fills device (DMI) and SoC names from getprop. htop, btop, glances, fastfetch and inxi in the guest, and native Termux htop, show real values. Per-interface network byte counters come from Android's `netstats` system service (no permission needed), so the btop network panel works natively and under chroot-ng. The same values rebuild `/proc/net/dev` for htop's network meter and psutil, natively through the hook and in proot and chroot-ng guests. |
| GPU | `gpu_proot` adds KGSL Turnip (Vulkan) and Freedreno KGSL (OpenGL, Ubuntu); see [GPU Acceleration](#gpu-acceleration). |
| Big CPU cores | GitHub Termux gets the Termux:X11 sharedUid build (if the regular build is already installed, the installer updates it and explains how to switch to the sharedUid build), so Samsung One UI does not confine Termux apps to small cores while the X11 screen is shown ([termux-x11#1022](https://github.com/termux/termux-x11/issues/1022)). Measured: XFCE processes move from `/moderate` (4 cores) to `/top-app` (all 8), and an 8-thread sysbench in the container goes from 4809 to 19576 events/s (about 4.1×) |

Runtime measurements (`prun true`, `find /usr`, vkmark) are in [Benchmarks](#benchmarks).

Known limits:
- On this device's Termux:X11, the xMeM-patched Turnip fails to create an X11 swapchain (native Termux Turnip does too), so on-screen Vulkan uses Turnip 24.2.6 and vkcube does not start.
- Battery statistics have no source on Android and stay empty. Network counters need the Android 16/17 `netstats` interface (verified on this device), and proot guests cannot list network interfaces, so their btop network panel stays empty. `/proc/net/dev` reports only bytes and packets; error and drop columns are 0.
- iftop and nethogs capture packets through raw sockets and need root.
- Path translation uses only seccomp traps; there is no LD_PRELOAD fast path.
- The guest has no persistent D-Bus session, so GSettings (dconf) changes are not saved. File open and save dialogs work.

## Termux API Integration

The native setup installs the `termux-api` package. It downloads and opens the
Termux:API, Termux:Float, Termux:Widget and Termux:Boot APKs for GitHub Termux,
and opens the corresponding F-Droid pages for F-Droid Termux. Complete those
installations in Android. `--proot-only` skips these steps.
[Termux installation guide](https://github.com/termux/termux-app#installation).

### Auto-enabled

- **X11 clipboard sync** — a bidirectional Android↔X11 daemon starts with XFCE.
- **Wayland clipboard** — handled by Anland; the X11 polling daemon is not started.

### Available via App Installer

| Tool | Description |
|------|-------------|
| Panel Battery (`api_conky_battery`) | XFCE Generic Monitor script for battery level/temperature; add the panel item manually |
| Brightness Control | Screen brightness slider for XFCE panel |
| Volume Control | Media volume slider for XFCE panel |
| Notification | Send notifications to Android notification bar |
| TTS Speech | Text-to-speech via Android TTS engine |
| Speech Recognition | Speech-to-text via Android STT engine |
| Wallpaper Sync | Apply XFCE wallpaper to Android home screen |

## Korean Locale (optional)

Displays the XFCE menu/settings/app UI in Korean. Since Termux's bionic libc doesn't support `setlocale(LC_MESSAGES)`, this is worked around via **LD_PRELOAD-based gettext hooking**.

> This approach is implemented based on a method shared by 미코 (Minigi Korea) community member 흡혈귀왕. 🙏

Native Korean input (`korean_input` for fcitx5, or `nimf`) and UI localization
(`korean_locale`) are separate App Installer items. A fresh base installation selects
no IME. The native selection is stored in `~/.config/termux-xfce/input-method` and
loaded by `$PREFIX/etc/profile.d/termux-xfce-input.sh`. Installing an IME selects it;
installing another switches the selection. Removing the selected IME clears it,
while rerunning setup migrates an existing selection. Restart XFCE to apply. Wayland clears these X11 IME variables and uses
the Android keyboard through Anland.

If you type Hangul with the Android soft keyboard's Korean layout (Samsung Keyboard
etc.), Backspace removes the whole composing syllable instead of its last jamo.
Termux:X11 only imitates composition and never tells the keyboard what is being
composed, so the keyboard sends a plain delete; no Termux:X11 setting changes this.
Keep "Enforce char based input" off (the default), because it blocks composition
entirely. To delete jamo by jamo, select nimf, keep the Android keyboard on its English
layout, and switch nimf to Hangul with Shift+Space. Adding
`{macro: 'SHIFT SPACE', display: '한/영'}` to the Termux:X11 extra keys config gives a
one-tap toggle. Text pasted with the keyboard's
clipboard button can come out garbled because Termux:X11 replays it as key presses
(termux/termux-x11#1124), and nimf in Hangul mode turns Latin letters into jamo. Paste
with Ctrl+V inside X11 apps instead: the sync daemon and Termux:X11 "Clipboard sharing"
already mirror the Android clipboard into the X11 clipboard.

The locale installer needs a ZIP containing `ko/LC_MESSAGES/*.mo`; the GUI asks for
it, or the CLI accepts `KOREAN_LOCALE_ZIP=/path/to/locale.zip`. See the
[App Installer guide](app-installer/README.md#korean-input-and-localization).

Proot Korean input (`korean_proot`) installs its own locale and nimf/fcitx5 packages
and writes `/etc/profile.d/termux-xfce-locale.sh` inside the container. `prun` executes
commands through a Bash login shell, which loads the container profiles; interactive
`prun` uses the configured `PROOT_SHELL`.

| File | Role |
|------|------|
| `assets/force_gettext.c` | gettext hook C source (built with `clang -shared`) |
| `domain/locale_ko.sh` | Places `.mo` catalogs + builds the `.so` |
| `$PREFIX/lib/force_gettext.so` | Runtime-injected shared object |

## App Installer

Install and remove extra apps, system tools, and Termux API tools in the GUI.

```bash
app-installer          # All categories
app-installer wine     # Wine apps only
```

From the usix-termux checkout, the headless CLI supports:

```bash
bash app-installer/app-install.sh list
bash app-installer/app-install.sh list Wine
bash app-installer/app-install.sh install vlc
bash app-installer/app-install.sh status vlc
bash app-installer/app-install.sh remove vlc
```

- **Search** — one list with category labels and name search in YAD, with a Zenity fallback
- **Termux native first** — GIMP, Inkscape, Thunderbird install as native
- **proot auto-routing** — LibreOffice, VS Code, DBeaver, etc. install inside proot
- **proot launchers** — open the distro and user selected at install time, including after a default distro change
- **Upgrade** — in the GUI, installed Claude Code, Codex CLI, Antigravity CLI
  (`agy`), Notion, and Korean Locale (`korean_locale`) entries offer *Upgrade*.
  Claude Code targets its pinned version and can restore a backup after a failed
  download, wrapper install, or version smoke check; this does not test `/login`.
  Codex CLI and Antigravity CLI update to their pinned versions without that rollback
  flow. Notion refreshes its Firefox launcher, and Korean Locale rebuilds
  `force_gettext.so` and its RC block without re-selecting a catalog ZIP.

Upgrades are GUI-only; the CLI has no `upgrade` or `rollback` subcommand. App IDs,
install targets and limitations are listed in the
[App Installer README](app-installer/README.md).

Source: [yanghoeg/App-Installer](https://github.com/yanghoeg/App-Installer) (Git Submodule)

## Shell (zsh + Powerlevel10k)

The installer sets **zsh** as the default shell and configures Powerlevel10k automatically.

```bash
p10k configure        # Reconfigure p10k prompt

# Auto-installed aliases
ll          # eza -alhgF
ls          # eza -lF --icons
cat         # bat
htop        # termux-xfce-hostinfo exec htop
btop        # termux-xfce-hostinfo exec btop
gpu-info    # show Adreno GPU model
zink        # run app with Zink forced
hud         # run app with FPS overlay
zrunhud     # run proot app with Zink + FPS overlay
shutdown    # terminate all Termux user processes (kill -9 -1)
```

## What Gets Installed

### Termux Native (except `--proot-only`)

| Category | Packages |
|----------|----------|
| Base utils | wget, unzip, which, ncurses-utils, dbus, pulseaudio, yad, zenity, termux-api, termux-services |
| XFCE | xfce4, xfce4-goodies, firefox, flameshot, papirus-icon-theme, pavucontrol-qt, fontconfig-utils, libuv, libsimdutf |
| Display server | x11: termux-x11-nightly, xdotool, xclip, wmctrl, mesa-demos, util-linux<br>wayland: Anland 5.13.3, patched KWin/Xwayland/Mesa, pipewire, util-linux, xdotool, xclip, wmctrl |
| Plasma (wayland only) | plasma-workspace, plasma-desktop, kscreen, systemsettings, plasma-integration, plasma-pa, milou, spectacle |
| CLI | git, zsh, eza, bat, fzf, ripgrep, fd, sd, zoxide, lazygit, gitui, git-delta, difftastic, starship, atuin, zellij, htop, procs, dust, duf, ncdu, yazi, glow, tealdeer, xh, uv, onefetch, jq, fastfetch, netcat-openbsd |
| APKs | Termux:X11 (x11) or Anland (wayland), Termux:API, Termux:Float, Termux:Widget, Termux:Boot |

### proot (optional)

| distro | base | entry command |
|--------|------|---------------|
| ubuntu | Ubuntu (proot-distro) | `ubuntu` |
| archlinux | Arch Linux (proot-distro) | `archlinux` |

> `btop`, optional X11/proot GPU packages, Korean input and Wine are App Installer
> items. The base package lists do not require TUR or root-repo. Wayland is the
> exception for graphics: it installs the pinned Mesa/KWin/Xwayland stack itself.

The package lists are maintained in [domain/packages.sh](domain/packages.sh) and
the [X11](adapters/output/display_x11.sh) / [Wayland](adapters/output/display_wayland.sh)
adapters. Proot setup also installs distro-specific utilities and desktop tools,
including Conky, Zenity and Onboard.

## Wine — Two Backends

You can choose between two Windows-app backends, and **install both side by side**.

| | Wine (Box64+Staging) | Wine (Hangover) |
|---|---|---|
| Approach | Emulates all of Wine through Box64 | Wine runs native arm64; **only app binaries** go through FEX/ARM64EC |
| Location | inside proot, or glibc-runner | Termux native (no proot needed) |
| Source | Kron4ek/Wine-Builds tarball | Termux x11-repo `hangover` package |
| Default WINEPREFIX | Proot user’s `$HOME/.wine`, or Termux `$HOME/.wine` without proot | Termux `$HOME/.wine-hangover` |
| Wrapper | `$PREFIX/bin/wine-box64` | `$PREFIX/bin/wine-hangover` |

`wine` on your PATH is a **dispatcher that forwards to the active backend**. Wine apps
(Notepad++, 7-Zip, SumatraPDF, WinMerge) are installed into whichever backend's
WINEPREFIX is active at install time.

```bash
wine-backend              # show active backend + install status
wine-backend hangover     # switch to Hangover
wine-backend box64        # switch to Box64 + Wine-Staging
wine notepad.exe          # run through the active backend
wine-hangover notepad.exe # target a backend explicitly
```

> The default prefixes are separate, and switching backends does not migrate Windows
> apps. Each installed Wine app records its target backend and prefix, so its
> launcher and removal keep targeting that prefix even after switching backends.
> To move an app to the other backend through App Installer, remove it first, switch
> backends, then install it again. Performance and app compatibility depend on the
> device and workload. See the
> [Wine guide](app-installer/README.md#wine--two-backends).

## Autostart on Boot

`termux-services` (runit) plus the Termux:Boot APK bring services up right after the
device boots.

```bash
pkg install openssh # prerequisite for this example
sv-enable sshd      # register (starts on boot)
sv-disable sshd     # unregister
sv status sshd      # check
sv up sshd          # start now
```

The installer creates `~/.termux/boot/start-services`, which starts runit and acquires
`termux-wake-lock` when at least one runit service is enabled (preventing unnecessary
battery drain when no background services are enabled; stopping the desktop also
preserves the wake-lock while runit services remain active). An existing file is never
overwritten.

> Android requires the Termux:Boot app to be **opened at least once** after install
> before it becomes active.

## Android System Optimization

### Raise the phantom-process count limit (Android 12+)

Android 12+ can terminate background processes. This command raises the
phantom-process count limit; it does not disable every process-killing policy, and
its effect depends on the Android version and vendor. See the
[Termux Android 12 notice](https://github.com/termux/termux-app#termux-application),
then run it over ADB, from a PC or [from the phone itself](#adb-on-the-phone-itself-no-pc).

```bash
adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"
```

### App memory limit (Android 17+)

Android 17 limits each app's memory based on the device's total RAM. Termux runs XFCE,
proot and other programs in one app, so a heavy session can be killed by this limit.
The exit description then contains `MemoryLimiter:AnonSwap`. Check the limit and
exempt Termux over ADB (from a PC or the phone itself). The commands follow the
[Android 17 documentation](https://developer.android.com/about/versions/17/behavior-changes-all#app-memory-limits)
and have not been tested here. Run `id -u` in Termux to get the UID.

```bash
adb shell am memory-limiter status
adb shell am memory-limiter ignore <termux-uid>
```

### ADB on the phone itself (no PC)

On Android 11+, Termux can run `adb` against its own phone over Wireless debugging, so the
commands above need no computer.

```bash
pkg install android-tools
```

1. Connect the phone to Wi-Fi and turn on **Developer options → Wireless debugging**.
2. Tap **Pair device with pairing code**. Use split screen or a floating window to see the
   code and Termux at the same time.
3. In Termux, using the ports shown on that screen (the pairing port differs from the
   connection port on the Wireless debugging screen):

   ```bash
   adb pair localhost:<pairing-port> <code>
   adb connect localhost:<port>
   adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"
   ```

### Disable Battery Optimization

**Android Settings → Apps → Termux** and the selected display app (Termux:X11 or
Anland) → Battery → **Unrestricted**. Menu names vary by device.

### Wakelock

`termux-wake-lock` is invoked automatically when `startXFCE` runs.

---

## Troubleshooting

**Installation failed, or you want to report a problem**
The full output of the last run is in `~/termux-xfce-install.log`. Attach it to a
[bug report](https://github.com/yanghoeg/usix-termux/issues/new?template=bug_report.yml)
right after the failing run, because each run overwrites it.

**The installer seems stuck**
Large packages take a while; the elapsed time next to the package keeps counting, and a
warning appears after 5 minutes without output. Keep Termux in the foreground, then
press Ctrl+C and rerun the installer if nothing moves: installed packages are skipped.
`termux-change-repo` selects a different mirror.

**Android refuses to install Termux, Termux:X11 or Termux:Boot (Android 17 / One UI 9)**
These APKs target an old SDK, and One UI 9 may refuse to install them. Already installed
apps keep working. Turn off the app compatibility policies in Developer options and
allow the app; [termux-app#5297](https://github.com/termux/termux-app/issues/5297)
reports `2026090201` and `2026010720`.

**SSH or other LAN access is blocked (Google Play Termux on Android 17)**
The Google Play build targets a newer SDK, so Android 17's local network permission
blocks LAN access ([termux-app#5165](https://github.com/termux/termux-app/issues/5165)).
Use the GitHub or F-Droid build.

**Termux or the desktop is killed in the background (Android 12+)**
Raise the [phantom-process limit](#raise-the-phantom-process-count-limit-android-12) and
set Termux and the display app to [Unrestricted](#disable-battery-optimization).
On Android 17, a kill that mentions `MemoryLimiter:AnonSwap` is the
[app memory limit](#app-memory-limit-android-17).

**The desktop uses software rendering**
Install `gpu_native` from App Installer, then restart with `startXFCE`. Without an Adreno
GPU (`cat /sys/class/kgsl/kgsl-3d0/gpu_model` prints nothing) software rendering is
expected. If Zink cannot create a swapchain on Termux:X11, `startXFCE` prints a warning
and falls back to software rendering instead of showing a black screen. Check the
renderer with `glxinfo -B` in a desktop terminal. vkcube does not start on this
Termux:X11 (see the [known limits](#ptrace-free-runtime-and-host-info-bridge)).

**Mouse clicks or arrow keys stop working after Alt-Tab (Termux:X11)**
Release the modifier by pressing Alt again, or use Android gestures to switch apps. This
behavior was reported in [#781](https://github.com/termux/termux-x11/issues/781); upstream
closed it with the merged [stale-modifier fix](https://github.com/termux/termux-x11/pull/1025).
Check the installed APK version before treating this as an unresolved upstream bug. For
Samsung DeX, also check Termux:X11 → Preferences → Keyboard → **Intercept system
shortcuts**.

**Backspace deletes a whole Hangul syllable, or pasted text is garbled**
Both come from how Termux:X11 handles the Android keyboard; see
[Korean Locale](#korean-locale-optional) for the nimf setup and the Ctrl+V workaround.

**Services do not start on boot**
Open the Termux:Boot app once after installing it ([Autostart on Boot](#autostart-on-boot)).

**`app-installer submodule` error, or `app-installer` stops working**
Run `git submodule update --init --recursive` in the checkout, and keep the checkout:
the installed `app-installer` command points to it.

**Plasma popups crash on Wayland**
This is a known blocker of the experimental Wayland backend; see
[known blockers](docs/wayland-anland.md#known-blockers). Use the default X11 backend.

## Tests

Run from the usix-termux checkout:

```bash
bash tests/run_tests.sh
bash tests/run_tests.sh install_matrix
bash tests/run_tests.sh display_wayland modern_install
bash app-installer/tests/run_tests.sh
```

The runner is the source of truth for suite names and test counts. Host coverage
includes ports, adapters, domains, generated launchers, input/GPU migrations, install
dispatch and mocked end-to-end flows. Wayland runtime tests execute the supervisor
with mock processes and need Python 3. `force_gettext` builds a normalization harness
with AddressSanitizer and UndefinedBehaviorSanitizer, requiring Clang or GCC with
sanitizer support.

See the [installation matrix guide](tests/INSTALL_MATRIX.md) for coverage and the
boundary between host tests and device installation scripts. App Installer has
[separate test suites](app-installer/README.md#tests) and a
[device verification checklist](app-installer/TEST_LOG.md). Passing host tests does
not establish that installation, graphics, input, audio or authentication work on an
Android device.

## Project Structure

The installer follows a **hexagonal (ports & adapters) architecture**: `install.sh`
selects the adapters, and the domain code calls only the port functions. The distro
abstraction keeps the Ubuntu and Arch code paths unified.

```
usix-termux/
├── install.sh                    ← entry point + DI container
├── ports/                        ← contract definitions (interfaces)
├── adapters/
│   ├── input/                    ← CLI args / interactive prompts
│   └── output/                   ← pkg adapters, UI, script builders
├── domain/
│   ├── packages.sh               ← package list definitions
│   ├── termux_env.sh             ← Termux environment (API APKs, clipboard sync)
│   ├── xfce_env.sh               ← XFCE setup
│   ├── proot_env.sh              ← proot logic (Ubuntu/Arch common)
│   └── locale_ko.sh              ← Korean locale (LD_PRELOAD gettext hook)
├── assets/                       ← desktop image, gettext hook and hostinfo C sources
├── runtime/                      ← Anland session supervisor
├── docs/                         ← Anland setup and limitations
├── tests/                        ← automated tests and installation matrix guide
└── app-installer/                ← extra app GUI (Git Submodule)
    ├── install.sh                ← searchable YAD list
    ├── app-install.sh            ← headless list/install/remove/status CLI
    └── domain/installers/        ← per-app handlers (including removal-only entries)
```

## Branch Strategy

| Branch | Purpose |
|--------|---------|
| `main` | Default branch used by the one-line installer |
| `dev` | Development and validation before promotion to `main` |

The parent repository records a specific App Installer submodule commit.
`.gitmodules` names `dev` as its tracking branch; ordinary
`git submodule update --init --recursive` checks out the recorded commit.

## Contributing

Bug reports and PRs are welcome via GitHub Issues / Pull Requests. Use the
[device report](https://github.com/yanghoeg/usix-termux/issues/new?template=device_report.yml)
form to tell us how it runs on your phone, and the
[bug report](https://github.com/yanghoeg/usix-termux/issues/new?template=bug_report.yml)
form (with `~/termux-xfce-install.log`) when something fails.

If this project helps you, a ⭐ helps others find it.
