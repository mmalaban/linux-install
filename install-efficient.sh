#!/bin/bash
set -Eeuo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Error: This script must be run with sudo: \"sudo $0\"" >&2
    exit 1
fi

DRY_RUN=false
MIGRATE_CONFIGS=false
LATEX_INSTALL=none
LATEX_INSTALL_EXPLICIT=""
usage() { echo "Usage: sudo $0 [-n] [--migrate-configs] [--latex-min-install|--latex-full-install]"; }

while [[ $# -gt 0 ]]; do
    case $1 in
        -n) DRY_RUN=true ;;
        --latex-min-install|--latex-full-install)
            mode=minimal
            [[ $1 == --latex-full-install ]] && mode=full
            if [[ -n $LATEX_INSTALL_EXPLICIT && $LATEX_INSTALL_EXPLICIT != "$mode" ]]; then
                echo "Error: --latex-min-install and --latex-full-install are mutually exclusive." >&2
                exit 1
            fi
            LATEX_INSTALL_EXPLICIT=$mode
            LATEX_INSTALL=$mode
            ;;
        --migrate-configs) MIGRATE_CONFIGS=true ;;
        --) shift; break ;;
        -*) echo "Error: Unknown option: $1" >&2; usage; exit 1 ;;
        *) echo "Error: Unexpected argument: $1" >&2; usage; exit 1 ;;
    esac
    shift
done
if [[ $# -gt 0 ]]; then
    echo "Error: Unexpected argument: $1" >&2; usage; exit 1
fi

run_cmd() {
    if [[ $DRY_RUN == true ]]; then
        printf '[DRY RUN]'; printf ' %q' "$@"; printf '\n'
    else
        "$@"
    fi
}

link_path() {
    local source=$1 destination=$2 kind=$3 backup="${2}.backup.$(date +%Y%m%d-%H%M%S)"
    if [[ ($kind == directory && ! -d $source) || ($kind == file && ! -f $source) ]]; then
        echo "Error: Missing config source: $source" >&2; return 1
    fi
    if [[ -L $destination ]]; then
        if [[ $(readlink -f "$destination") == "$(readlink -f "$source")" ]]; then
            echo "[SKIP] '$destination' already links to repository config."; return 0
        fi
        echo "Error: '$destination' is a symlink to a different target; refusing to replace it." >&2; return 1
    fi
    if [[ -e $destination ]]; then
        if [[ $MIGRATE_CONFIGS != true ]]; then
            echo "Error: '$destination' already exists. Re-run with --migrate-configs to back it up and link repository config." >&2; return 1
        fi
        echo "[BACKUP] '$destination' -> '$backup'"
        run_cmd mv -- "$destination" "$backup" || return 1
    fi
    run_cmd mkdir -p "$(dirname "$destination")" || return 1
    echo "[LINK] '$destination' -> '$source'"
    run_cmd ln -s -- "$source" "$destination"
}

link_config() {
    link_path "$REPO_DIR/config/$1" "${XDG_CONFIG_HOME:-$USER_HOME/.config}/$1" directory
}
link_gitconfig() { link_path "$REPO_DIR/config/git/.gitconfig" "$USER_HOME/.gitconfig" file; }
link_bashrc_file() { link_path "$REPO_DIR/config/bashrc.d/$1" "$USER_HOME/.bashrc.d/$1" file; }

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
REPO_DIR=$SCRIPT_DIR
TARGET_USER=${SUDO_USER:-root}
USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
if [[ -z $USER_HOME ]]; then echo "Error: Could not determine target user's home directory." >&2; exit 1; fi
if ! command -v dnf &>/dev/null; then echo "Error: This script requires Fedora with dnf." >&2; exit 1; fi

run_cmd rpm --import https://packages.microsoft.com/keys/microsoft.asc
VSCODE_REPO='[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc'
if [[ $DRY_RUN == true ]]; then
    echo "[DRY RUN] write /etc/yum.repos.d/vscode.repo"
else
    printf '%s\n' "$VSCODE_REPO" > /etc/yum.repos.d/vscode.repo
fi

apps=(
    autoconf automake bat bison btop byacc ccache cmake code cscope dfu-util diffstat
    doxygen dtc eza fastfetch flex fzf gcc-c++ gettext git-lfs ghostty gperf helix indent
    libheif-tools libtool libusb1-devel ltrace ninja-build patch patchutils perf pdftk-java
    python3-devel python3-pip python3-setuptools python3-wheel python3.13 python3.13-devel
    sdl2-compat-devel strace subversion systemd-devel systemtap syncthing syncthing-tools uv
    valgrind xclip 7zip ffmpeg file fd-find ImageMagick jq poppler-utils resvg ripgrep zoxide yazi
)
case $LATEX_INSTALL in
    full) latex_packages=(texlive-scheme-full); echo "--- LaTeX installation mode: full ---" ;;
    minimal) latex_packages=(texlive-latex texlive-collection-basic); echo "--- LaTeX installation mode: minimal ---" ;;
    *) latex_packages=(); echo "--- LaTeX installation: skipped (optional; use --latex-min-install or --latex-full-install) ---" ;;
esac

echo "--- Detected Fedora system ---"
# Snapshot installed names once and install all missing base packages in one DNF transaction.
declare -A installed_rpms=()
while IFS= read -r name; do installed_rpms[$name]=1; done < <(rpm -qa --qf '%{NAME}\n')
missing=()
for app in "${apps[@]}"; do
    if [[ ${installed_rpms[$app]+yes} || ($app == ffmpeg && $(command -v ffmpeg || true)) ]]; then
        echo "[SKIP] '$app' is already installed."
    else
        echo "[INSTALLING] '$app'..."
        missing+=("$app")
    fi
done

# Enable supplemental repositories only when their packages are absent.
if ! command -v lazygit &>/dev/null; then
    echo "[INSTALLING] 'lazygit' via COPR..."
    run_cmd dnf copr enable -y dejan/lazygit
    missing+=(lazygit)
else echo "[SKIP] 'lazygit' is already installed."; fi
if [[ ! ${installed_rpms[bat-extras]+yes} ]]; then
    run_cmd dnf copr enable -y awood/bat-extras
    missing+=(bat-extras)
fi
if ! command -v tailscale &>/dev/null; then
    echo "[INSTALLING] 'tailscale' via official install script..."
    run_cmd bash -o pipefail -c 'curl -fsSL https://tailscale.com/install.sh | sh'
else echo "[SKIP] 'tailscale' is already installed."; fi
if [[ ! ${installed_rpms[yazi]+yes} ]]; then run_cmd dnf copr enable -y lihaohong/yazi; fi

nvidia_gpu=false
for vendor_file in /sys/bus/pci/devices/*/vendor; do
    [[ -r $vendor_file ]] || continue
    if [[ $(<"$vendor_file") == 0x10de ]]; then nvidia_gpu=true; break; fi
done
if [[ $nvidia_gpu == true ]]; then
    if [[ ${installed_rpms[xorg-x11-drv-nvidia-cuda]+yes} ]]; then echo "[SKIP] 'xorg-x11-drv-nvidia-cuda' is already installed."
    else echo "[INSTALLING] 'xorg-x11-drv-nvidia-cuda' (NVIDIA GPU detected)..."; missing+=(xorg-x11-drv-nvidia-cuda); fi
else echo "[SKIP] 'xorg-x11-drv-nvidia-cuda' (no NVIDIA GPU detected)."; fi
for package in "${latex_packages[@]}"; do echo "[INSTALLING] '$package'..."; missing+=("$package"); done
if (! command -v claude &>/dev/null || ! command -v codex &>/dev/null) && (! command -v node &>/dev/null || ! command -v npm &>/dev/null); then
    echo "[INSTALLING] 'nodejs' and 'npm' (required for Claude Code and Codex)..."
    missing+=(nodejs npm)
fi
if ((${#missing[@]})); then run_cmd dnf install -y "${missing[@]}"; fi

if ! command -v claude &>/dev/null; then run_cmd npm install -g @anthropic-ai/claude-code; fi
if ! command -v codex &>/dev/null; then run_cmd npm install -g @openai/codex; fi
if command -v oh-my-posh &>/dev/null; then echo "[SKIP] 'oh-my-posh' is already installed."
else run_cmd bash -o pipefail -c 'curl -fsSL https://ohmyposh.dev/install.sh | bash -s -- -d /usr/local/bin'; fi

echo "--- Enabling persistent services ---"
if command -v syncthing &>/dev/null; then
    if systemctl is-enabled "syncthing@$TARGET_USER" &>/dev/null; then echo "[SKIP] 'syncthing@$TARGET_USER' service is already enabled."
    else run_cmd systemctl enable --now "syncthing@$TARGET_USER"; fi
fi
if command -v tailscale &>/dev/null; then
    if systemctl is-enabled tailscaled &>/dev/null; then echo "[SKIP] 'tailscaled' service is already enabled."
    else run_cmd systemctl enable --now tailscaled; fi
fi
echo "--- Installation complete ---"

if ! command -v flatpak &>/dev/null; then run_cmd dnf install -y flatpak; fi
flatpak_apps=(com.bambulab.BambuStudio com.brave.Browser com.obsproject.Studio
    com.super_productivity.SuperProductivity md.obsidian.Obsidian com.rustdesk.RustDesk
    org.onlyoffice.desktopeditors org.localsend.localsend_app org.telegram.desktop)
if [[ $DRY_RUN == true ]]; then
    echo "[DRY RUN] flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
    for app in "${flatpak_apps[@]}"; do echo "[DRY RUN] flatpak install -y flathub $app"; done
else
    if ! flatpak remotes | grep '^flathub' >/dev/null; then run_cmd flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo; fi
    declare -A installed_flatpaks=()
    while IFS= read -r app; do installed_flatpaks[$app]=1; done < <(flatpak list --app --columns=application)
    for app in "${flatpak_apps[@]}"; do
        if [[ ${installed_flatpaks[$app]+yes} ]]; then echo "[SKIP] '$app' is already installed."
        else run_cmd flatpak install -y flathub "$app"; fi
    done
fi
echo "--- Flatpak apps installed ---"

for file in welcome customize aliases tmux; do link_bashrc_file "$file" || exit 1; done
for config in fastfetch ohmyposh tmux ghostty helix; do link_config "$config" || exit 1; done
link_gitconfig || exit 1

FONT_DIR=$USER_HOME/.local/share/fonts
echo "--- Installing Meslo Nerd Font ---"
if compgen -G "$FONT_DIR/Meslo*.*tf" >/dev/null; then echo "[SKIP] Meslo Nerd Font is already installed."
elif [[ $DRY_RUN == true ]]; then echo "[DRY RUN] download and install Meslo Nerd Font in $FONT_DIR"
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
