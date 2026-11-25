#!/usr/bin/env bash
# mod/linux/nvidia.sh — 57u44 NVIDIA Container Toolkit for `linux init`:
# lets Docker containers use the NVIDIA card (docker run --gpus all). The
# common profile installs it right after Docker, on machines with an
# NVIDIA card (_linux_if_nvidia). The NVIDIA driver itself isn't
# installed here. Following
# https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html.

LINUX_NVIDIA_REPO=https://nvidia.github.io/libnvidia-container

# _linux_nvidia_repo — adds NVIDIA's repository of the toolkit, unless it
# is configured already: the apt source (with the key kept armored in
# /etc/apt/keyrings, like Docker's, so gnupg isn't needed), or the .repo
# file for dnf and zypper. Arch carries the toolkit in its own
# repositories.
_linux_nvidia_repo() {
    case "$LINUX_PKG_MANAGER" in
        apt-get)
            grep -rqs nvidia.github.io/libnvidia-container /etc/apt/sources.list /etc/apt/sources.list.d/ &&
                return 0
            _linux_root install -m 0755 -d /etc/apt/keyrings &&
                _linux_root curl -fsSL --proto '=https' -o /etc/apt/keyrings/nvidia-container-toolkit.asc \
                    "$LINUX_NVIDIA_REPO/gpgkey" &&
                _linux_root chmod a+r /etc/apt/keyrings/nvidia-container-toolkit.asc &&
                _linux_root_write /etc/apt/sources.list.d/nvidia-container-toolkit.list <<EOF &&
deb [signed-by=/etc/apt/keyrings/nvidia-container-toolkit.asc] $LINUX_NVIDIA_REPO/stable/deb/\$(ARCH) /
EOF
                _linux_pkg_refresh
            ;;
        dnf|yum)
            [[ -e /etc/yum.repos.d/nvidia-container-toolkit.repo ]] && return 0
            _linux_root curl -fsSL --proto '=https' -o /etc/yum.repos.d/nvidia-container-toolkit.repo \
                "$LINUX_NVIDIA_REPO/stable/rpm/nvidia-container-toolkit.repo"
            ;;
        zypper)
            zypper lr 2>/dev/null | grep -qw nvidia-container-toolkit && return 0
            _linux_root zypper --non-interactive addrepo \
                "$LINUX_NVIDIA_REPO/stable/rpm/nvidia-container-toolkit.repo" &&
                _linux_root zypper --non-interactive --gpg-auto-import-keys refresh
            ;;
        pacman)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# linux_nvidia_toolkit_install — installs the NVIDIA Container Toolkit and
# registers its runtime with Docker. Docker is restarted only when its
# configuration had to change (the first time), since a restart stops
# every running container; the ones that were running are started again
# afterwards (containers without a restart policy, such as those of 57u44,
# would stay stopped otherwise). Safe to repeat.
linux_nvidia_toolkit_install() {
    local daemon_json=/etc/docker/daemon.json running

    if [[ "$LINUX_PKG_MANAGER" == apk ]]; then
        echo "common: NVIDIA publishes no Container Toolkit for Alpine, skipping it"
        return 0
    fi

    _linux_nvidia_repo &&
        _linux_pkg_install nvidia-container-toolkit || return 1

    if grep -qs nvidia-container-runtime "$daemon_json"; then
        return 0   # Docker knows the nvidia runtime already
    fi

    _linux_root nvidia-ctk runtime configure --runtime=docker || return 1

    if (( ${LINUX_INIT_DRY_RUN:-0} )); then
        echo "  would restart docker, starting again the containers that were running"
        return 0
    fi

    if [[ -d /run/systemd/system ]]; then
        running=$(_linux_root docker ps -q)
        echo "restarting docker to load the nvidia runtime..."
        _linux_root systemctl restart docker || return 1
        if [[ -n "$running" ]]; then
            # shellcheck disable=SC2086  # one argument per container id
            _linux_root docker start $running >/dev/null
        fi
    else
        echo "57u44: restart the docker daemon yourself to load the nvidia runtime" >&2
    fi
}
