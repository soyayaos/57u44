#!/usr/bin/env bash
# mod/linux/distro.sh — 57u44 Linux distribution detection and a thin
# layer over its package manager, for the commands that set up the
# system (mod/linux/init.sh).
#
# Detection reads /etc/os-release: ID (e.g. "linuxmint") and ID_LIKE (the
# distros it derives from, e.g. "ubuntu debian"). The first of those
# that belongs to a known family picks the package manager, so
# derivatives (Mint, Pop!_OS, Rocky, Alma, Manjaro, EndeavourOS, ...) work
# without being listed; if none is known, the family is guessed from
# whichever package manager is installed.
#
#   family   package manager   distros (by ID / ID_LIKE)
#   debian   apt-get           debian, ubuntu
#   fedora   dnf (yum)         fedora, rhel, centos
#   arch     pacman            arch
#   suse     zypper            suse, opensuse, opensuse-*, sles
#   alpine   apk               alpine

LINUX_OS_RELEASE="${LINUX_OS_RELEASE:-/etc/os-release}"

# Filled in by linux_distro_detect.
LINUX_DISTRO_NAME=""     # PRETTY_NAME, for messages
LINUX_DISTRO_VERSION=""  # VERSION_ID, e.g. "13", "24.04", "9.4" (empty on rolling releases)
LINUX_DISTRO_FAMILY=""   # debian | fedora | arch | suse | alpine
LINUX_PKG_MANAGER=""     # apt-get | dnf | yum | pacman | zypper | apk
LINUX_DISTRO_CHAIN=()    # ID, the ID_LIKE words, then the family: the
                         # lookup order for package-name overrides

# _linux_os_release_get KEY — prints KEY's value from LINUX_OS_RELEASE,
# unquoted (the file is parsed, not sourced, so nothing in it is run).
_linux_os_release_get() {
    local line value
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == "$1="* ]] || continue
        value="${line#*=}"
        value=${value#[\"\']}
        value=${value%[\"\']}
        printf '%s' "$value"
        return 0
    done < "$LINUX_OS_RELEASE"
}

# linux_distro_is KEY... — succeeds if the detected distro is one of KEY
# (a distro ID or family) or derives from one (via ID_LIKE): e.g. Rocky
# Linux "is" rocky, rhel, centos and fedora. Needs linux_distro_detect.
linux_distro_is() {
    local key word
    for key in "$@"; do
        for word in "${LINUX_DISTRO_CHAIN[@]}"; do
            [[ "$word" == "$key" ]] && return 0
        done
    done
    return 1
}

# _linux_family_of NAME — prints the family of a distro ID/ID_LIKE word;
# fails if NAME belongs to none of the known ones.
_linux_family_of() {
    case "$1" in
        debian|ubuntu)                   echo debian ;;
        fedora|rhel|centos)              echo fedora ;;
        arch)                            echo arch ;;
        suse|opensuse|opensuse-*|sles)   echo suse ;;
        alpine)                          echo alpine ;;
        *)                               return 1 ;;
    esac
}

# linux_distro_detect — fills in the LINUX_DISTRO_* / LINUX_PKG_MANAGER
# variables above; fails (with a message) if neither os-release nor the
# installed package managers say what this system is.
linux_distro_detect() {
    local id="" id_like="" word family="" pm=""
    local -a words=()
    local -A seen=()

    if [[ -r "$LINUX_OS_RELEASE" ]]; then
        id=$(_linux_os_release_get ID)
        id_like=$(_linux_os_release_get ID_LIKE)
        LINUX_DISTRO_NAME=$(_linux_os_release_get PRETTY_NAME)
        # shellcheck disable=SC2034  # read by profile hooks (mod/linux/init/*.sh)
        LINUX_DISTRO_VERSION=$(_linux_os_release_get VERSION_ID)
    fi
    LINUX_DISTRO_NAME="${LINUX_DISTRO_NAME:-${id:-unknown Linux}}"

    read -r -a words <<<"$id $id_like"
    for word in "${words[@]}"; do
        family=$(_linux_family_of "$word") && break
        family=""
    done

    if [[ -z "$family" ]]; then
        for pm in apt-get dnf yum pacman zypper apk; do
            command -v "$pm" >/dev/null 2>&1 || continue
            case "$pm" in
                apt-get) family=debian ;;
                dnf|yum) family=fedora ;;
                pacman)  family=arch ;;
                zypper)  family=suse ;;
                apk)     family=alpine ;;
            esac
            break
        done
    fi

    if [[ -z "$family" ]]; then
        echo "57u44: unsupported Linux distribution (ID='$id', ID_LIKE='$id_like'): no known package manager found" >&2
        return 1
    fi

    case "$family" in
        debian) pm=apt-get ;;
        fedora)
            pm=dnf
            if ! command -v dnf >/dev/null 2>&1 && command -v yum >/dev/null 2>&1; then
                pm=yum   # older RHEL/CentOS
            fi
            ;;
        arch)   pm=pacman ;;
        suse)   pm=zypper ;;
        alpine) pm=apk ;;
    esac

    # shellcheck disable=SC2034  # read by profile setup steps (mod/linux/init/*.sh)
    LINUX_DISTRO_FAMILY="$family"
    LINUX_PKG_MANAGER="$pm"
    LINUX_DISTRO_CHAIN=()
    for word in "${words[@]}" "$family"; do
        [[ -n "${seen[$word]+x}" ]] && continue
        seen["$word"]=1
        LINUX_DISTRO_CHAIN+=("$word")
    done
}

# _linux_run CMD [ARG...] — runs a command as the current user, e.g. for
# changes in the user's own home (~/.local/bin); with LINUX_INIT_DRY_RUN=1
# (set by `linux init --dry-run` and `linux tune --dry-run`) only prints
# what it would run. Hooks run every command that changes something
# through this or _linux_root.
_linux_run() {
    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        printf '  would run:'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi

    "$@"
}

# _linux_run_stdin CMD [ARG...] — like _linux_run, for a command that
# reads a script from stdin (sh -s, docker run -i ... sh -s): with
# LINUX_INIT_DRY_RUN=1 prints the command and then the script itself.
_linux_run_stdin() {
    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        _linux_run "$@"
        sed 's/^/    | /'
        return 0
    fi

    "$@"
}

# _linux_root CMD [ARG...] — like _linux_run, but as root: directly when
# already root, via sudo otherwise.
_linux_root() {
    if (( EUID == 0 )); then
        _linux_run "$@"
        return
    fi

    if (( ! ${LINUX_INIT_DRY_RUN:-0} )) && ! command -v sudo >/dev/null 2>&1; then
        echo "57u44: root rights needed to run $1: run 57u44 as root or install sudo" >&2
        return 1
    fi

    _linux_run sudo "$@"
}

# _linux_root_write FILE — writes stdin to FILE as root (via sudo when
# not root); with LINUX_INIT_DRY_RUN=1 only shows what it would write.
_linux_root_write() {
    local content
    content=$(cat)

    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        printf '  would write %s:\n' "$1"
        printf '%s\n' "$content" | sed 's/^/    | /'
        return 0
    fi

    if (( EUID == 0 )); then
        printf '%s\n' "$content" > "$1"
    else
        printf '%s\n' "$content" | sudo tee "$1" >/dev/null
    fi
}

# Package files installed from a URL (see _linux_pkg_install_url) are
# downloaded here once and reused by later runs. A system directory, not
# the user's cache: apt reads a local package file as its unprivileged
# _apt user, which can't get into a home directory that is closed to
# others (as homes usually are) and would complain about it.
LINUX_DOWNLOAD_DIR="${LINUX_DOWNLOAD_DIR:-/var/cache/57u44/downloads}"

# _linux_deb_arch — this machine's Debian architecture name (amd64,
# arm64, armhf, ...), for {arch} in package file URLs.
_linux_deb_arch() {
    if command -v dpkg >/dev/null 2>&1; then
        dpkg --print-architecture
        return
    fi
    case "$(uname -m)" in
        x86_64)  echo amd64 ;;
        aarch64) echo arm64 ;;
        armv7l)  echo armhf ;;
        i?86)    echo i386 ;;
        *)       uname -m ;;
    esac
}

# _linux_pkg_install_url URL — installs a package file published at URL
# (https only), e.g. a release .deb from GitHub: downloads it into
# LINUX_DOWNLOAD_DIR unless an earlier run already did, then installs it
# with the package manager, which pulls in its dependencies (and leaves
# it alone if that version is already installed). Only .deb files with
# apt-get for now.
_linux_pkg_install_url() {
    local url="$1" file
    file="$LINUX_DOWNLOAD_DIR/${url##*/}"

    if [[ "$LINUX_PKG_MANAGER" != apt-get || "$url" != *.deb ]]; then
        echo "57u44: can't install $url: only .deb files with apt-get are supported for now" >&2
        return 1
    fi

    if [[ ! -s "$file" ]]; then
        if ! { _linux_root mkdir -p "$LINUX_DOWNLOAD_DIR" &&
               _linux_root curl -fsSL --proto '=https' --tlsv1.2 -o "$file.part" "$url" &&
               _linux_root mv "$file.part" "$file"; }; then
            echo "57u44: failed to download $url" >&2
            return 1
        fi
    fi

    _linux_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$file"
}

# _linux_pkg_refresh — brings the package index up to date before
# upgrading/installing. dnf/yum refresh by themselves; pacman is left
# out on purpose: on Arch the index may only be refreshed together with
# a full upgrade (see _linux_pkg_upgrade) — installing from a refreshed
# index without upgrading ("partial upgrade") can break the system.
_linux_pkg_refresh() {
    case "$LINUX_PKG_MANAGER" in
        apt-get) _linux_root apt-get update ;;
        zypper)  _linux_root zypper --non-interactive refresh ;;
        apk)     _linux_root apk update ;;
    esac
}

# _linux_pkg_upgrade — upgrades every installed package, without
# questions. apt keeps locally modified config files (--force-confold)
# instead of stopping to ask about them; openSUSE's rolling releases
# (Tumbleweed, Slowroll) are upgraded with `zypper dup`, as they require.
_linux_pkg_upgrade() {
    case "$LINUX_PKG_MANAGER" in
        apt-get)
            _linux_root env DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y \
                -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
            ;;
        dnf|yum) _linux_root "$LINUX_PKG_MANAGER" upgrade -y ;;
        pacman)  _linux_root pacman -Syu --noconfirm ;;
        zypper)
            case "${LINUX_DISTRO_CHAIN[0]:-}" in
                opensuse-tumbleweed|opensuse-slowroll) _linux_root zypper --non-interactive dup ;;
                *)                                     _linux_root zypper --non-interactive update ;;
            esac
            ;;
        apk)     _linux_root apk upgrade ;;
    esac
}

# _linux_pkg_install PKG... — installs packages non-interactively,
# skipping the ones already installed.
_linux_pkg_install() {
    case "$LINUX_PKG_MANAGER" in
        apt-get) _linux_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        dnf|yum) _linux_root "$LINUX_PKG_MANAGER" install -y "$@" ;;
        pacman)  _linux_root pacman -S --needed --noconfirm "$@" ;;
        zypper)  _linux_root zypper --non-interactive install "$@" ;;
        apk)     _linux_root apk add "$@" ;;
    esac
}

# _linux_require_cmd CMD [PKG_SPEC] [LABEL] — checks whether CMD is
# available via `command -v`. If missing, resolves PKG_SPEC (same format
# as package list lines in mod/linux/init.sh; defaults to CMD) and offers
# to install it interactively.
#
# Return codes:
#   0 — CMD is available (already present, just installed, or --dry-run)
#   2 — skipped (declined by user, non-interactive shell, or no package
#       for this distro); a message explaining why is printed
#   1 — installation failed or CMD is still missing after installing
_linux_require_cmd() {
    local cmd="$1" spec="${2:-$1}" label="${3:-steps requiring $1}"
    local answer=""
    local -a pkgs=()

    command -v "$cmd" >/dev/null 2>&1 && return 0

    if [[ -z "$LINUX_PKG_MANAGER" ]]; then
        linux_distro_detect || return 1
    fi

    mapfile -t pkgs < <(_linux_pkg_resolve "$spec")
    if (( ${#pkgs[@]} == 0 )); then
        echo "  skipping $label: $cmd is not installed (no package configured for $LINUX_DISTRO_NAME)"
        return 2
    fi

    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        echo "  $cmd not found; would offer to install: ${pkgs[*]}"
        return 0
    fi

    if [[ ! -t 0 ]]; then
        echo "  skipping $label: $cmd is not installed (non-interactive shell)"
        return 2
    fi

    read -r -p "Command '$cmd' is not installed. Install ${pkgs[*]}? [y/N] " answer || {
        echo
        echo "  skipping $label: $cmd is not installed (installation of ${pkgs[*]} declined)"
        return 2
    }

    case "$answer" in
        [Yy]|[Yy][Ee][Ss])
            _linux_pkg_install "${pkgs[@]}" || return 1
            if ! command -v "$cmd" >/dev/null 2>&1; then
                echo "57u44: $cmd is still not found after installing ${pkgs[*]}" >&2
                return 1
            fi
            return 0
            ;;
        *)
            echo "  skipping $label: $cmd is not installed (installation of ${pkgs[*]} declined)"
            return 2
            ;;
    esac
}
