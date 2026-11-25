#!/usr/bin/env bash
# mod/linux/docker.sh — 57u44 Docker Engine installation for `linux init`
# (the common profile runs it before installing any package lists, see
# mod/linux/init/common.sh) and the docker invocation used by builds from
# source (mod/linux/build.sh).
#
# Docker CE comes from Docker's own repository where Docker publishes one
# (Debian, Ubuntu and their derivatives, Fedora, RHEL and its rebuilds),
# with the compose and buildx plugins; Arch, openSUSE and Alpine, which
# Docker doesn't publish for, get their own docker packages. Following
# https://docs.docker.com/engine/install/.

# _linux_docker_repo_apt — adds Docker's apt repository (key in
# /etc/apt/keyrings/docker.asc), unless a download.docker.com source is
# configured already; refreshes the index either way, so the packages
# can be installed right away.
_linux_docker_repo_apt() {
    local os=debian codename=""

    if grep -rqs download.docker.com /etc/apt/sources.list /etc/apt/sources.list.d/; then
        _linux_pkg_refresh
        return
    fi

    # Derivatives (Mint, Pop!_OS, LMDE, ...) use the repository of the
    # release they are based on, which their os-release names.
    if linux_distro_is ubuntu; then
        os=ubuntu
        codename=$(_linux_os_release_get UBUNTU_CODENAME)
    elif [[ "${LINUX_DISTRO_CHAIN[0]}" != debian ]]; then
        codename=$(_linux_os_release_get DEBIAN_CODENAME)
    fi
    [[ -n "$codename" ]] || codename=$(_linux_os_release_get VERSION_CODENAME)
    if [[ -z "$codename" ]]; then
        echo "57u44: can't tell which $os release this is (no VERSION_CODENAME in $LINUX_OS_RELEASE)" >&2
        return 1
    fi

    _linux_pkg_install ca-certificates curl &&
        _linux_root install -m 0755 -d /etc/apt/keyrings &&
        _linux_root curl -fsSL --proto '=https' -o /etc/apt/keyrings/docker.asc \
            "https://download.docker.com/linux/$os/gpg" &&
        _linux_root chmod a+r /etc/apt/keyrings/docker.asc &&
        _linux_root_write /etc/apt/sources.list.d/docker.sources <<EOF &&
Types: deb
URIs: https://download.docker.com/linux/$os
Suites: $codename
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
        _linux_pkg_refresh
}

# _linux_docker_repo_dnf — adds Docker's dnf repository, unless it is
# there already: fedora for Fedora, centos for CentOS Stream, rhel for
# RHEL and its rebuilds (Rocky, Alma).
_linux_docker_repo_dnf() {
    local os=rhel

    [[ -e /etc/yum.repos.d/docker-ce.repo ]] && return 0

    case "${LINUX_DISTRO_CHAIN[0]}" in
        fedora) os=fedora ;;
        centos) os=centos ;;
    esac
    _linux_root curl -fsSL --proto '=https' -o /etc/yum.repos.d/docker-ce.repo \
        "https://download.docker.com/linux/$os/docker-ce.repo"
}

# linux_docker_install — installs Docker Engine, starts it now and at
# every boot, and adds the user running 57u44 to the docker group so that
# docker works without sudo (from their next login on: until then
# _linux_docker_cmd falls back to sudo). Parts already in place are left
# alone, so it is safe to repeat.
linux_docker_install() {
    local user
    local -a pkgs

    case "$LINUX_DISTRO_FAMILY" in
        debian)
            _linux_docker_repo_apt || return 1
            pkgs=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
            ;;
        fedora)
            _linux_docker_repo_dnf || return 1
            pkgs=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
            ;;
        arch)   pkgs=(docker docker-compose docker-buildx) ;;
        suse)   pkgs=(docker docker-compose docker-buildx) ;;
        alpine) pkgs=(docker docker-cli-compose docker-cli-buildx) ;;
        *)
            echo "57u44: don't know how to install Docker on $LINUX_DISTRO_NAME" >&2
            return 1
            ;;
    esac

    _linux_pkg_install "${pkgs[@]}" || return 1

    if [[ -d /run/systemd/system ]]; then
        _linux_root systemctl enable --now docker || return 1
    elif command -v rc-update >/dev/null 2>&1; then
        _linux_root rc-update add docker default &&
            _linux_root rc-service docker start || return 1
    else
        echo "57u44: neither systemd nor OpenRC is running here: start the docker daemon yourself" >&2
    fi

    user="${SUDO_USER:-$(id -un)}"
    if [[ "$user" != root ]] && ! id -nG "$user" 2>/dev/null | grep -qw docker; then
        if command -v usermod >/dev/null 2>&1; then
            _linux_root usermod -aG docker "$user" || return 1
        else
            _linux_root addgroup "$user" docker || return 1   # Alpine (busybox)
        fi
        echo "added $user to the docker group: docker works without sudo from the next login on"
    fi
}

# _linux_docker_cmd — prints how to call docker right now: "docker" when
# the daemon answers the current user, "sudo docker" when it answers only
# root (e.g. right after linux_docker_install added the user to the
# docker group, before they logged in again); nothing if docker isn't
# usable at all.
_linux_docker_cmd() {
    command -v docker >/dev/null 2>&1 || return 0

    if docker info >/dev/null 2>&1; then
        echo docker
    elif (( EUID != 0 )) && command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        echo sudo docker
    fi
}
