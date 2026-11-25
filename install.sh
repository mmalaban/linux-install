#!/bin/bash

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

run_cmd() {
    if [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] $*"
    else
        "$@"
    fi
}

link_config() {
    local name="$1"
    local source="$REPO_DIR/config/$name"
    local destination="$USER_HOME/.config/$name"
    link_path "$source" "$destination" directory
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
if [[ -n "$SUDO_USER" ]]; then
    USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
else
    USER_HOME="$(getent passwd root | cut -d: -f6)"
fi
if [[ -z "$USER_HOME" ]]; then
    echo "Error: Could not determine target user's home directory." >&2
    exit 1
fi

# --- Setup repo for VS Code ----
sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc &&
echo -e "[code]\nname=Visual Studio Code\nbaseurl=https://packages.microsoft.com/yumrepos/vscode\nenabled=1\nautorefresh=1\ntype=rpm-md\ngpgcheck=1\ngpgkey=https://packages.microsoft.com/keys/microsoft.asc" | sudo tee /etc/yum.repos.d/vscode.repo > /dev/null


# Fedora package manager setup
if ! command -v dnf &> /dev/null; then
    echo "Error: This script requires Fedora with dnf."
    exit 1
fi

INSTALL_CMD="dnf install -y"
UPDATE_CMD="sudo dnf update -y && flatpak update -y"

apps=(
    "ghostty"
    "autoconf"
    "automake"
    "bat"
    "bat-extras"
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
    "gperf"
    "indent"
    "libheif-tools"
    "libtool"
    "libusb1-devel"
    "ltrace"
    "neovim"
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
    "xorg-x11-drv-nvidia-cuda"
    "7zip"
    "ffmpeg"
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

# Install lazygit
if command -v lazygit &> /dev/null; then
    echo "[SKIP] 'lazygit' is already installed."
else
    echo "[INSTALLING] 'lazygit' via COPR..."
    run_cmd dnf copr enable -y dejan/lazygit
    run_cmd dnf install -y lazygit
fi

# Install Tailscale via official install script
if command -v tailscale &> /dev/null; then
    echo "[SKIP] 'tailscale' is already installed."
else
    echo "[INSTALLING] 'tailscale' via official install script..."
    if [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] curl -fsSL https://tailscale.com/install.sh | sh"
    else
        curl -fsSL https://tailscale.com/install.sh | sh
    fi
fi


# Yazi is provided through the COPR documented by its installation guide.
run_cmd dnf copr enable -y lihaohong/yazi
# Iterate through the app list
for app in "${apps[@]}"; do
    if command -v "$app" &> /dev/null; then
        echo "[SKIP] '$app' is already installed."
    else
        echo "[INSTALLING] '$app'..."
        run_cmd $INSTALL_CMD "$app"
    fi
done

# Install LaTeX dependencies only when explicitly requested.
for latex_package in "${latex_packages[@]}"; do
    echo "[INSTALLING] '$latex_package'..."
    run_cmd $INSTALL_CMD "$latex_package"
done

# Install Claude Code via npm (requires Node.js and npm)
if command -v claude &> /dev/null; then
    echo "[SKIP] 'claude' (Claude Code) is already installed."
else
    echo "[INSTALLING] 'claude' (Claude Code) via npm..."
    if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
        echo "[INSTALLING] 'nodejs' and 'npm' (required for Claude Code)..."
        run_cmd $INSTALL_CMD nodejs npm
    fi
    if [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] npm install -g @anthropic-ai/claude-code"
    else
        npm install -g @anthropic-ai/claude-code
    fi
fi

# Install Codex via npm (requires Node.js and npm)
if command -v codex &> /dev/null; then
    echo "[SKIP] 'codex' is already installed."
else
    echo "[INSTALLING] 'codex' via npm..."
    if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
        echo "[INSTALLING] 'nodejs' and 'npm' (required for Codex)..."
        run_cmd $INSTALL_CMD nodejs npm
    fi
    if [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] npm install -g @openai/codex"
    else
        npm install -g @openai/codex
    fi
fi

# Install Oh My Posh via official installer
if command -v oh-my-posh &> /dev/null; then
    echo "[SKIP] 'oh-my-posh' is already installed."
else
    echo "[INSTALLING] 'oh-my-posh' via official installer..."
    if [ "$DRY_RUN" = true ]; then
        echo "[DRY RUN] curl -s https://ohmyposh.dev/install.sh | bash -s -- -d /usr/local/bin"
    else
        curl -s https://ohmyposh.dev/install.sh | bash -s -- -d /usr/local/bin
    fi
fi

# --- Enable persistent services ---
echo "--- Enabling persistent services ---"

if command -v syncthing &>/dev/null; then
    if systemctl is-enabled "syncthing@$SUDO_USER" &>/dev/null; then
        echo "[SKIP] 'syncthing@$SUDO_USER' service is already enabled."
    else
        echo "[ENABLING] 'syncthing@$SUDO_USER' service (persistent across reboots)..."
        run_cmd systemctl enable --now "syncthing@$SUDO_USER"
    fi
fi

if command -v tailscale &>/dev/null; then
    if systemctl is-enabled tailscaled &>/dev/null; then
        echo "[SKIP] 'tailscaled' service is already enabled."
    else
        echo "[ENABLING] 'tailscaled' service (persistent across reboots)..."
        run_cmd systemctl enable --now tailscaled
    fi
fi

echo "--- Installation complete ---"

# --- Install Flatpak apps ---
echo "--- Setting up Flatpak ---"

if ! command -v flatpak &> /dev/null; then
    echo "[INSTALLING] 'flatpak'..."
    run_cmd $INSTALL_CMD flatpak
fi

if flatpak remotes | grep -q "^flathub"; then
    echo "[SKIP] Flathub remote is already configured."
else
    echo "[ADDING] Flathub remote..."
    run_cmd flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
fi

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

for flatpak_app in "${flatpak_apps[@]}"; do
    if flatpak list --app | grep -q "^$flatpak_app"; then
        echo "[SKIP] '$flatpak_app' is already installed."
    else
        echo "[INSTALLING] '$flatpak_app' via Flatpak..."
        run_cmd flatpak install -y flathub "$flatpak_app"
    fi
done

echo "--- Flatpak apps installed ---"

# --- Link repository-managed Bash and application configs ---
BASHRC_D="$USER_HOME/.bashrc.d"
for bashrc_file in welcome customize aliases tmux; do
    link_bashrc_file "$bashrc_file" || exit 1
done

for config_name in fastfetch ohmyposh tmux; do
    link_config "$config_name" || exit 1
done

# --- Install Meslo Nerd Font ---
FONT_DIR="$USER_HOME/.local/share/fonts"

echo "--- Installing Meslo Nerd Font ---"
if fc-list | grep -qi "meslo"; then
    echo "[SKIP] Meslo Nerd Font is already installed."
else
    run_cmd mkdir -p "$FONT_DIR"
    TEMP_ZIP=$(mktemp /tmp/MesloNF.XXXXXX.zip)
    run_cmd curl -Lo "$TEMP_ZIP" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/Meslo.zip"
    run_cmd unzip -o "$TEMP_ZIP" -d "$FONT_DIR"
    run_cmd rm "$TEMP_ZIP"
    run_cmd chown -R "$SUDO_USER:$SUDO_USER" "$FONT_DIR"
    run_cmd fc-cache -fv
    echo "--- Meslo Nerd Font installed ---"
fi

# Config directories are linked from the repository above.

