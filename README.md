# Fedora Linux Setup

A Bash installer and configuration repository for setting up a Fedora workstation. `install.sh` installs a curated set of command-line tools and desktop applications, enables selected services, installs a font, and links the repository's user configuration files into the target user's home directory.

## Requirements

- Fedora with `dnf`
- Bash
- Run the installer with `sudo`
- Internet access for package repositories, application installers, and the Nerd Font download

The installer targets the user who invoked `sudo` (`SUDO_USER`); when run directly as root, it targets root. Repository-managed config files are linked by absolute path, so keep this repository in place after installation.

## Usage

From the project directory:

```bash
sudo ./install.sh -n
sudo ./install.sh
```

The first command performs a dry run: commands are printed rather than executed, and file operations such as writing the VS Code repository file and installing the font are reported without being performed. Review the output before running the installer without `-n`.

Options:

| Option | Effect |
| --- | --- |
| `-n` | Dry run; do not run installation commands or perform the script's file writes. |
| `--migrate-configs` | Back up existing destinations that would receive repository config links, then create the links. Backups use a timestamp suffix. |
| `--latex-min-install` | Install the minimal LaTeX packages (`texlive-latex` and `texlive-collection-basic`). |
| `--latex-full-install` | Install `texlive-scheme-full`. |

LaTeX is skipped unless one of its options is supplied. The two LaTeX options are mutually exclusive. For example, preview a full LaTeX installation with `sudo ./install.sh -n --latex-full-install`.

The script imports the Microsoft package signing key and configures the VS Code repository, installs RPM and Flatpak packages when absent, and performs additional installation steps for selected tools (including lazygit, bat-extras, Tailscale, Yazi, Claude Code, Codex, and Oh My Posh). NVIDIA's CUDA driver package is installed only when an NVIDIA GPU is detected. Syncthing and Tailscale services are enabled when their commands are available. The script also installs Meslo Nerd Font if it is not already present.

## Installation failures

Failures in individual package, service, and Flatpak installation steps are recorded and the installer continues with other independent steps. Flatpak is installed before the Flathub remote and Flatpak apps; if Flatpak is unavailable after its install attempt, the Flatpak apps are skipped.

At the end, the script prints a failure summary and writes failed operation names and commands to `/var/log/linux-install-errors-<timestamp>.log`. It exits with a nonzero status if any tracked installation step failed. Command output is not copied into the log.

Failures while linking configurations or installing Meslo Nerd Font are not collected in this log and can still stop the script.

## Repository layout

- `install.sh` — Fedora setup and configuration-linking script.
- `config/bashrc.d/` — Bash startup snippets and aliases.
- `config/fastfetch/` — Fastfetch configuration.
- `config/ghostty/` — Ghostty configuration.
- `config/helix/` — Helix editor configuration.
- `config/ohmyposh/` — Oh My Posh theme configuration.
- `config/tmux/` — Tmux configuration.
- `config/git/.gitconfig` — Git configuration.
- `config/alacritty/` — Reserved configuration directory; currently empty.

The script links the Bash snippets into `~/.bashrc.d/`, application configuration directories into `${XDG_CONFIG_HOME:-~/.config}/`, and the Git config to `~/.gitconfig`. If `XDG_CONFIG_HOME` is set for the `sudo` invocation, that location is used for application configs.

Existing destination files or directories are not overwritten by default. If a destination already exists, the script stops and instructs you to re-run with `--migrate-configs`; it moves the existing item to a timestamped `.backup.*` path before creating the symlink. A symlink already pointing to a different target is refused even with migration enabled. A config source missing from the repository also causes the script to stop.
