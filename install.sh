#!/bin/bash
set -Eeuo pipefail

if [[ $EUID -ne 0 ]]; then
   echo "Error: This script must be run with sudo: \"sudo $0\""
   exit 1
fi

DRY_RUN=false
MIGRATE_CONFIGS=false
LATEX_INSTALL="none"
LATEX_INSTALL_EXPLICIT=""

usage() {
    echo "Usage: sudo $0 [-n] [--migrate-configs] [--latex-min-install|--latex-full-install]"
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -n)
            DRY_RUN=true
            ;;
        --latex-min-install)
            if [ -n "$LATEX_INSTALL_EXPLICIT" ] && [ "$LATEX_INSTALL_EXPLICIT" != "minimal" ]; then
                echo "Error: --latex-min-install and --latex-full-install are mutually exclusive."
                exit 1
            fi
            LATEX_INSTALL_EXPLICIT="minimal"
            LATEX_INSTALL="minimal"
            ;;
        --latex-full-install)
            if [ -n "$LATEX_INSTALL_EXPLICIT" ] && [ "$LATEX_INSTALL_EXPLICIT" != "full" ]; then
                echo "Error: --latex-min-install and --latex-full-install are mutually exclusive."
                exit 1
            fi
            LATEX_INSTALL_EXPLICIT="full"
            LATEX_INSTALL="full"
            ;;
        --migrate-configs)
            MIGRATE_CONFIGS=true
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "Error: Unknown option: $1"
            usage
            exit 1
            ;;
        *)
            echo "Error: Unexpected argument: $1"
            usage
            exit 1
            ;;
    esac
    shift
done

if [[ $# -gt 0 ]]; then
    echo "Error: Unexpected argument: $1"
    usage
    exit 1
fi

failures=()
ERROR_LOG="/var/log/linux-install-errors-$(date +%Y%m%d-%H%M%S).log"

run_cmd() {
    if [ "$DRY_RUN" = true ]; then
        printf '[DRY RUN]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

install_attempt() {
    local label="$1"
    shift
    echo "[INSTALLING] $label..."
    if ! run_cmd "$@"; then
        local message="$label failed (command: $*)"
        echo "[ERROR] $message" >&2
        failures+=("$message")
        if [ "$DRY_RUN" != true ]; then
            printf '%s\n' "$message" >> "$ERROR_LOG"
        fi
    fi
}

report_failures() {
    if ((${#failures[@]})); then
        echo "--- Installation completed with ${#failures[@]} failure(s) ---"
        printf ' - %s\n' "${failures[@]}"
        if [ "$DRY_RUN" != true ]; then
            echo "Failure log: $ERROR_LOG"
        fi
        return 1
    fi
    echo "--- Installation completed successfully ---"
    return 0
}

link_config() {
    local name="$1"
    local source="$REPO_DIR/config/$name"
    # sudo must preserve XDG_CONFIG_HOME to use the caller's custom config directory.
    local destination="${XDG_CONFIG_HOME:-$USER_HOME/.config}/$name"
    link_path "$source" "$destination" directory
}

link_gitconfig() {
    local source="$REPO_DIR/config/git/.gitconfig"
    local destination="$USER_HOME/.gitconfig"
    link_path "$source" "$destination" file
}

link_bashrc_file() {
    local name="$1"
    local source="$REPO_DIR/config/bashrc.d/$name"
    local destination="$USER_HOME/.bashrc.d/$name"
    link_path "$source" "$destination" file
}

link_path() {
    local source="$1"
    local destination="$2"
    local kind="$3"
    local backup="${destination}.backup.$(date +%Y%m%d-%H%M%S)"

    if [[ ( "$kind" == directory && ! -d "$source" ) || ( "$kind" == file && ! -f "$source" ) ]]; then
        echo "Error: Missing config source: $source" >&2
        return 1
    fi
    if [[ -L "$destination" ]]; then
        if [[ "$(readlink -f "$destination")" == "$(readlink -f "$source")" ]]; then
            echo "[SKIP] '$destination' already links to repository config."
            return 0
        fi
        echo "Error: '$destination' is a symlink to a different target; refusing to replace it." >&2
        return 1
    fi
    if [[ -e "$destination" ]]; then
        if [[ "$MIGRATE_CONFIGS" != true ]]; then
            echo "Error: '$destination' already exists. Re-run with --migrate-configs to back it up and link repository config." >&2
            return 1
        fi
        echo "[BACKUP] '$destination' -> '$backup'"
        run_cmd mv -- "$destination" "$backup" || return 1
    fi
    run_cmd mkdir -p "$(dirname "$destination")" || return 1
    echo "[LINK] '$destination' -> '$source'"
    run_cmd ln -s -- "$source" "$destination"
}

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
REPO_DIR="$SCRIPT_DIR"
TARGET_USER="${SUDO_USER:-root}"
USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [[ -z "$USER_HOME" ]]; then
    echo "Error: Could not determine target user's home directory." >&2
    exit 1
fi

# Fedora package manager setup
if ! command -v dnf &> /dev/null; then
    echo "Error: This script requires Fedora with dnf."
    exit 1
fi

# --- Setup repo for VS Code ----
run_cmd rpm --import https://packages.microsoft.com/keys/microsoft.asc
VSCODE_REPO="[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc"
if [ "$DRY_RUN" = true ]; then
    echo "[DRY RUN] write /etc/yum.repos.d/vscode.repo"
else
    printf '%s\n' "$VSCODE_REPO" > /etc/yum.repos.d/vscode.repo
fi

INSTALL_CMD=(dnf install -y)

apps=(
    "autoconf"
    "automake"
    "bat"
    "bison"
    "btop"
    "byacc"
    "ccache"
    "cmake"
    "code"
    "cscope"
    "dfu-util"
    "diffstat"
    "doxygen"
    "dtc"
    "eza"
    "fastfetch"
    "flex"
    "fzf"
    "gcc-c++"
    "gettext"
    "git-lfs"
    "ghostty"
    "gperf"
    "helix"
    "indent"
    "libheif-tools"
    "libtool"
    "libusb1-devel"
    "ltrace"
    "ninja-build"
    "patch"
    "patchutils"
    "perf"
    "pdftk-java"
    "python3-devel"
    "python3-pip"
    "python3-setuptools"
    "python3-wheel"
    "python3.13"
    "python3.13-devel"
    "sdl2-compat-devel"
    "strace"
    "subversion"
    "systemd-devel"
    "systemtap"
    "syncthing"
    "syncthing-tools"
    "uv"
    "valgrind"
    "xclip"
    "7zip"
    "ffmpeg-free"
    "file"
    "fd-find"
    "ImageMagick"
    "jq"
    "poppler-utils"
    "resvg"
    "ripgrep"
    "zoxide"
    "yazi"
)

if [ "$LATEX_INSTALL" = "full" ]; then
    latex_packages=("texlive-scheme-full")
    echo "--- LaTeX installation mode: full ---"
elif [ "$LATEX_INSTALL" = "minimal" ]; then
    latex_packages=("texlive-latex" "texlive-collection-basic")
    echo "--- LaTeX installation mode: minimal ---"
else
    latex_packages=()
    echo "--- LaTeX installation: skipped (optional; use --latex-min-install or --latex-full-install) ---"
fi

echo "--- Detected Fedora system ---"

# Install apps provided by COPR or upstream installers.
if command -v lazygit &> /dev/null; then
    echo "[SKIP] 'lazygit' is already installed."
else
    install_attempt "lazygit COPR" dnf copr enable -y dejan/lazygit
    install_attempt "lazygit" dnf install -y lazygit
fi

if ! rpm -q --quiet bat-extras; then
    install_attempt "bat-extras COPR" dnf copr enable -y awood/bat-extras
    install_attempt "bat-extras" dnf install -y bat-extras
fi

if command -v tailscale &> /dev/null; then
    echo "[SKIP] 'tailscale' is already installed."
else
    install_attempt "Tailscale" bash -o pipefail -c 'curl -fsSL https://tailscale.com/install.sh | sh'
fi

if ! rpm -q --quiet yazi; then
    install_attempt "Yazi COPR" dnf copr enable -y lihaohong/yazi
fi

for app in "${apps[@]}"; do
    if rpm -q --quiet "$app"; then
        echo "[SKIP] '$app' is already installed."
    else
        install_attempt "$app" "${INSTALL_CMD[@]}" "$app"
    fi
done

nvidia_gpu=false
for vendor_file in /sys/bus/pci/devices/*/vendor; do
    [[ -r "$vendor_file" ]] || continue
    if [[ "$(<"$vendor_file")" == "0x10de" ]]; then
        nvidia_gpu=true
        break
    fi
done

if [ "$nvidia_gpu" = true ]; then
    if rpm -q --quiet xorg-x11-drv-nvidia-cuda; then
        echo "[SKIP] 'xorg-x11-drv-nvidia-cuda' is already installed."
    else
        install_attempt "NVIDIA CUDA driver" "${INSTALL_CMD[@]}" xorg-x11-drv-nvidia-cuda
    fi
else
    echo "[SKIP] 'xorg-x11-drv-nvidia-cuda' (no NVIDIA GPU detected)."
fi

for latex_package in "${latex_packages[@]}"; do
    install_attempt "$latex_package" "${INSTALL_CMD[@]}" "$latex_package"
done

if ! command -v claude &> /dev/null || ! command -v codex &> /dev/null; then
    if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
        install_attempt "Node.js and npm" "${INSTALL_CMD[@]}" nodejs npm
    fi
fi
if command -v npm &> /dev/null; then
    if ! command -v claude &> /dev/null; then
        install_attempt "Claude Code" npm install -g @anthropic-ai/claude-code
    fi
    if ! command -v codex &> /dev/null; then
        install_attempt "Codex" npm install -g @openai/codex
    fi
fi

if command -v oh-my-posh &> /dev/null; then
    echo "[SKIP] 'oh-my-posh' is already installed."
else
    install_attempt "Oh My Posh" bash -o pipefail -c 'curl -fsSL https://ohmyposh.dev/install.sh | bash -s -- -d /usr/local/bin'
fi

# --- Enable persistent services ---
if command -v syncthing &>/dev/null; then
    if systemctl is-enabled "syncthing@$TARGET_USER" &>/dev/null; then
        echo "[SKIP] 'syncthing@$TARGET_USER' service is already enabled."
    else
        install_attempt "Syncthing service" systemctl enable --now "syncthing@$TARGET_USER"
    fi
fi

if command -v tailscale &>/dev/null; then
    if systemctl is-enabled tailscaled &>/dev/null; then
        echo "[SKIP] 'tailscaled' service is already enabled."
    else
        install_attempt "Tailscale service" systemctl enable --now tailscaled
    fi
fi


# --- Install Flatpak and Flatpak apps ---
flatpak_apps=(
    "com.bambulab.BambuStudio"
    "com.brave.Browser"
    "com.obsproject.Studio"
    "com.super_productivity.SuperProductivity"
    "md.obsidian.Obsidian"
    "com.rustdesk.RustDesk"
    "org.onlyoffice.desktopeditors"
    "org.localsend.localsend_app"
    "org.telegram.desktop"
)

install_affine() {
    local release asset_url bundle
    release="$(curl -fsSL https://api.github.com/repos/toeverything/AFFiNE/releases/latest)" || return 1
    asset_url="$(jq -er '
        .assets[]
        | select(.name | test("^affine-.*-stable-linux-x64\\.flatpak$"))
        | .browser_download_url
    ' <<< "$release")" || return 1
    bundle="$(mktemp --suffix=.flatpak)" || return 1
    if curl -fL "$asset_url" -o "$bundle" && flatpak install --user -y "$bundle"; then
        rm -f "$bundle"
    else
        rm -f "$bundle"
        return 1
    fi
}

flatpak_ready=true
if ! command -v flatpak &> /dev/null; then
    install_attempt "Flatpak prerequisite" "${INSTALL_CMD[@]}" flatpak
    if [ "$DRY_RUN" = true ]; then
        flatpak_ready=true
    else
        command -v flatpak &> /dev/null || flatpak_ready=false
    fi
fi

if [ "$flatpak_ready" = true ]; then
    if ! flatpak remotes | grep -q "^flathub"; then
        if [ "$DRY_RUN" = true ]; then
            echo "[DRY RUN] flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
        else
            install_attempt "Flathub remote" flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
        fi
    fi

    installed_flatpaks="$(flatpak list --app --columns=application)"
    for flatpak_app in "${flatpak_apps[@]}"; do
        if grep -Fxq "$flatpak_app" <<< "$installed_flatpaks"; then
            echo "[SKIP] '$flatpak_app' is already installed."
        elif [ "$DRY_RUN" = true ]; then
            echo "[DRY RUN] flatpak install -y flathub $flatpak_app"
        else
            install_attempt "$flatpak_app" flatpak install -y flathub "$flatpak_app"
        fi
    done

    if grep -Fxq "pro.affine.app" <<< "$installed_flatpaks"; then
        echo "[SKIP] 'AFFiNE' is already installed."
    elif [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] fetch latest AFFiNE Linux x64 Flatpak from GitHub and install it with flatpak install --user"
    else
        install_attempt "AFFiNE latest Flatpak" install_affine
    fi
else
    echo "[SKIP] Flatpak apps because Flatpak installation failed." >&2
fi

# --- Link repository-managed Bash and application configs ---
for bashrc_file in welcome customize aliases tmux; do
    link_bashrc_file "$bashrc_file" || exit 1
done

for config_name in fastfetch ohmyposh tmux ghostty helix; do
    link_config "$config_name" || exit 1
done

link_gitconfig || exit 1

# --- Install Meslo Nerd Font ---
FONT_DIR="$USER_HOME/.local/share/fonts"

echo "--- Installing Meslo Nerd Font ---"
if compgen -G "$FONT_DIR/Meslo*.*tf" >/dev/null; then
    echo "[SKIP] Meslo Nerd Font is already installed."
elif [ "$DRY_RUN" = true ]; then
    echo "[DRY RUN] download and install Meslo Nerd Font in $FONT_DIR"
else
    run_cmd mkdir -p "$FONT_DIR"
    TEMP_ZIP=$(mktemp /tmp/MesloNF.XXXXXX.zip)
    trap 'rm -f "$TEMP_ZIP"' EXIT
    run_cmd curl -fLo "$TEMP_ZIP" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/Meslo.zip"
    run_cmd unzip -o "$TEMP_ZIP" -d "$FONT_DIR"
    run_cmd chown -R "$TARGET_USER:$(id -gn "$TARGET_USER")" "$FONT_DIR"
    run_cmd fc-cache -fv
    echo "--- Meslo Nerd Font installed ---"
fi
report_failures

