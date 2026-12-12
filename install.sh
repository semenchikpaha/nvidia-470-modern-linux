#!/usr/bin/env bash
# Install the patched NVIDIA 470 (Kepler) driver on a modern Linux kernel.
#
# This is a small wrapper around joanbm/nvidia-470xx-linux-mainline. The real
# work — downloading NVIDIA 470.256.02, applying the kernel patches, and
# building/installing the modules — is done by that project's own `install`
# script. Keeping the wrapper thin means a fix in the patch set reaches users
# here without a second copy of the patches.
set -euo pipefail

FORK_URL="https://github.com/semenchikpaha/nvidia-470xx-linux-mainline.git"
UPSTREAM_URL="https://github.com/joanbm/nvidia-470xx-linux-mainline.git"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/nvidia-470-modern-linux"
SRC_DIR="$CACHE_DIR/src"

DRY_RUN=0
DKMS=1
REPO_URL=""
DISTRO=""

usage() {
    cat <<'EOF'
NVIDIA 470 (Kepler) installer for modern Linux kernels.

Usage: ./install.sh [options]

Options:
  --dry-run        Check the system and print what would be done; change nothing.
  --dkms           Build with DKMS (default), so a kernel update rebuilds the
                   module automatically.
  --no-dkms        Do not pass --dkms; the NVIDIA installer will ask.
  --upstream       Clone joanbm/nvidia-470xx-linux-mainline instead of the
                   maintained fork.
  --repo URL       Use another git URL for the patch set.
  --dir PATH       Clone/build in PATH (default: ~/.cache/nvidia-470-modern-linux/src).
  -h, --help       Show this help.

Run as your normal user, not as root: the wrapper clones the patch set and
then asks for sudo only for the driver installation.

Kernel support comes from the patch set. As of December 2026 it covers Linux
6.8 through 7.4, with tentative patches for the next kernel series.
EOF
}

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

run() {
    if ((DRY_RUN)); then
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

while (($#)); do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --dkms)    DKMS=1 ;;
        --no-dkms) DKMS=0 ;;
        --upstream) REPO_URL="$UPSTREAM_URL" ;;
        --repo)
            (($# >= 2)) || die "--repo needs a URL"
            REPO_URL="$2"; shift ;;
        --dir)
            (($# >= 2)) || die "--dir needs a path"
            SRC_DIR="$2"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option: $1 (try --help)" ;;
    esac
    shift
done

if [[ -z "$REPO_URL" ]]; then
    REPO_URL="$FORK_URL"
fi

if [[ "$(id -u)" -eq 0 ]]; then
    die "run this as your normal user, not as root; it will ask for sudo"
fi

# ---- distro hint -----------------------------------------------------------

if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    DISTRO="${ID:-linux}"
fi

dep_hint() {
    local pkg="$1"
    case "$DISTRO" in
        debian|ubuntu|linuxmint|pop)
            printf '  sudo apt install %s\n' "$pkg" ;;
        fedora|rhel|centos)
            printf '  sudo dnf install %s\n' "$pkg" ;;
        arch|manjaro|endeavouros)
            printf '  sudo pacman -S %s\n' "$pkg" ;;
        opensuse*|suse*)
            printf '  sudo zypper install %s\n' "$pkg" ;;
        *)
            printf '  install %s with your package manager\n' "$pkg" ;;
    esac
}

headers_hint() {
    case "$DISTRO" in
        fedora|rhel|centos)
            printf '  sudo dnf install kernel-devel-%s kernel-headers\n' "$KERNEL" ;;
        arch|manjaro|endeavouros)
            printf '  sudo pacman -S linux-headers\n' ;;
        opensuse*|suse*)
            printf '  sudo zypper install kernel-devel\n' ;;
        *)
            dep_hint "linux-headers-$KERNEL" ;;
    esac
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'error: missing required command: %s\n' "$1" >&2
        dep_hint "$2" >&2
        exit 1
    }
}

log "checking dependencies"
need_cmd git git
need_cmd make make
need_cmd patch patch
need_cmd wget wget
if command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1; then
    :
else
    printf 'error: no C compiler found\n' >&2
    dep_hint gcc >&2
    exit 1
fi
if command -v sudo >/dev/null 2>&1 || command -v doas >/dev/null 2>&1; then
    :
else
    die "sudo or doas is required to install the driver"
fi

KERNEL="$(uname -r)"
if [[ ! -e "/lib/modules/$KERNEL/build" ]]; then
    printf 'error: kernel headers missing for %s\n' "$KERNEL" >&2
    headers_hint >&2
    exit 1
fi

if ((DKMS)); then
    if command -v dkms >/dev/null 2>&1; then
        :
    else
        printf 'error: --dkms needs the dkms command\n' >&2
        dep_hint dkms >&2
        exit 1
    fi
fi

if command -v lspci >/dev/null 2>&1; then
    if ! lspci -d 10de: 2>/dev/null | grep -qi nvidia; then
        warn "no NVIDIA PCI device found; continuing anyway"
    fi
fi

if command -v mokutil >/dev/null 2>&1 &&
   mokutil --sb-state 2>/dev/null | grep -qi 'secure boot enabled'; then
    warn "Secure Boot is enabled: sign/enroll the DKMS module (MOK) or the"
    warn "driver will not load. The NVIDIA installer can enroll a key."
fi

if pgrep -x Xorg >/dev/null 2>&1 || pgrep -x X >/dev/null 2>&1; then
    warn "an X server is running. Stop it before installing:"
    warn "  sudo systemctl isolate multi-user.target"
    warn "then log in on a TTY and run this script there."
fi

if ((DRY_RUN)); then
    log "dry run: system checks passed"
    echo
    echo "Would clone/update: $REPO_URL"
    echo "                  -> $SRC_DIR"
    if ((DKMS)); then
        echo "Would run:         (cd $SRC_DIR && ./install --dkms)"
    else
        echo "Would run:         (cd $SRC_DIR && ./install)"
    fi
    echo
    echo "Then the NVIDIA installer fetches 470.256.02 (~260 MB), applies the"
    echo "kernel patches, builds and installs the modules, and asks for a reboot."
    exit 0
fi

log "fetching the patch set: $REPO_URL"
if [[ -d "$SRC_DIR/.git" ]]; then
    if ! git -C "$SRC_DIR" fetch --depth=1 origin; then
        warn "fetch failed; keeping the existing checkout at $SRC_DIR"
    else
        git -C "$SRC_DIR" reset --hard FETCH_HEAD
    fi
else
    mkdir -p "$(dirname "$SRC_DIR")"
    if ! git clone --depth=1 "$REPO_URL" "$SRC_DIR"; then
        if [[ "$REPO_URL" != "$UPSTREAM_URL" ]]; then
            warn "clone from $REPO_URL failed; trying upstream"
            git clone --depth=1 "$UPSTREAM_URL" "$SRC_DIR"
        else
            die "could not clone the patch set"
        fi
    fi
fi

cd "$SRC_DIR"
log "running the patched NVIDIA installer (it will ask for sudo)"
log "kernel: $KERNEL, DKMS: $([[ $DKMS -eq 1 ]] && echo yes || echo no)"
if ((DKMS)); then
    ./install --dkms
else
    ./install
fi

log "done. Reboot to load the new module."
