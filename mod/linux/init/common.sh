#!/usr/bin/env bash
# mod/linux/init/common.sh — 57u44 `linux init common`: packages and
# settings every machine gets; `linux init` always applies this profile
# first, whatever profiles it is given.
# Package list format and the setup hook: mod/linux/init.sh.

# _linux_init_common_packages — the profile's package list.
_linux_init_common_packages() {
    cat <<'LIST'
# NAME [KEY=NAME[,NAME...]]... [only=KEY,...] [if=CONDITION] — see mod/linux/init.sh
7zip
htop
mc
apt-utils            fedora=dnf5-plugins  rhel=dnf-plugins-core  arch=pacman-contrib  suse=-  alpine=-
apt-transport-https  only=debian
curl
zip
sshfs                fedora=fuse-sshfs
sqlite3              fedora=sqlite  arch=sqlite  alpine=sqlite
restic
rsync
nvtop                if=nvidia  alpine=-
whois
uuid-runtime         fedora=util-linux  arch=util-linux  suse=util-linux  alpine=uuidgen
tree
bat
crash                arch=-  alpine=-
cryptsetup
dkms                 alpine=-
extrepo              only=debian
iotop
iperf3               suse=iperf
iptables-persistent  fedora=iptables-services  arch=-  suse=-  alpine=iptables
lm-sensors           fedora=lm_sensors  arch=lm_sensors  suse=sensors
mtr-tiny             fedora=mtr  arch=mtr  suse=mtr  alpine=mtr
partclone
ripgrep
secure-delete        only=debian
stress               suse=stress-ng  alpine=stress-ng
sysbench
ha                   from=source
LIST
}

# _linux_init_common_prepare — runs before any package list is installed:
# EPEL where it applies, then Docker, which builds from source use (see
# mod/linux/build.sh) and which is part of every machine's setup, and on
# machines with an NVIDIA card the NVIDIA Container Toolkit, so that
# containers can use the card (mod/linux/nvidia.sh).
_linux_init_common_prepare() {
    local rc=0

    _linux_common_epel || rc=1

    echo "common: installing Docker (where missing) and letting ${SUDO_USER:-$(id -un)} use it..."
    linux_docker_install || rc=1

    if _linux_if_nvidia; then
        echo "common: installing the NVIDIA Container Toolkit (an NVIDIA card is present)..."
        linux_nvidia_toolkit_install || rc=1
    fi

    return "$rc"
}

# _linux_common_epel — on RHEL and its rebuilds (Rocky, Alma,
# CentOS Stream) enables EPEL, where a good part of the lists comes from,
# together with CRB (CodeReady Builder), which EPEL packages depend on;
# EPEL's analog of extrepo. Fedora itself needs neither. Also swaps EL9's
# preinstalled curl-minimal for the full curl of the list: the two
# conflict, so installing curl alone would fail.
_linux_common_epel() {
    local major="${LINUX_DISTRO_VERSION%%.*}" crb=crb

    linux_distro_is rhel centos || return 0

    echo "common: enabling the EPEL and CRB repositories..."
    _linux_pkg_install dnf-plugins-core || return 1
    if [[ "${LINUX_DISTRO_CHAIN[0]}" == rhel ]]; then
        # Red Hat's own RHEL: CRB comes via subscription-manager and EPEL
        # isn't in its repositories, only on Fedora's servers.
        _linux_root subscription-manager repos \
            --enable "codeready-builder-for-rhel-${major}-$(uname -m)-rpms" || return 1
        _linux_pkg_install "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${major}.noarch.rpm" || return 1
    else
        (( major == 8 )) && crb=powertools   # CRB's name on EL8
        _linux_root dnf config-manager --set-enabled "$crb" || return 1
        _linux_pkg_install epel-release || return 1
    fi

    if rpm -q curl-minimal >/dev/null 2>&1; then
        _linux_root dnf install -y --allowerasing curl || return 1
    fi
}

# Recipes of packages built from source (_linux_src_<package>, see
# mod/linux/build.sh).

# _linux_src_ha — HA, Harri Hirvola's archiver from the 90s, for .ha
# archives (GPL-2.0, https://github.com/l-4-l/ha). No distro packages it,
# and the repository has no release tags and no working makefile (the one
# there is a stub), so it is built straight from its .c files, pinned to
# the newest commit (2024-09-23, "Fix compilation errors").
#
# machine.h declares HA's 32-bit types as long, which is 64-bit on
# today's Linux: ha then complains about the type sizes on every run and
# exits with code 23 even when it succeeded, which breaks its use in
# scripts. The build declares them as int (with the matching printf
# formats); the archives it makes stay byte-identical to those of a
# 32-bit build of the original code, and each reads the other's archives.
# shellcheck disable=SC2034  # read by linux_src_build
_linux_src_ha() {
    SRC_GIT=https://github.com/l-4-l/ha
    SRC_REF=46beda6a30bee158d0d149f94571815a34f9bbfa
    SRC_DEPS=(
        gcc
        'libc6-dev  fedora=glibc-devel  arch=-  suse=glibc-devel  alpine=musl-dev'
    )
    SRC_BUILD='sed -i -e "s/^typedef long S32B;/typedef int S32B;/" \
       -e "s/^typedef unsigned long U32B;/typedef unsigned int U32B;/" \
       -e "s/^#define F_32B \"ld\"/#define F_32B \"d\"/" \
       -e "s/^#define FX_32B \"lX\"/#define FX_32B \"X\"/" machine.h
grep -q "^typedef unsigned int U32B;" machine.h
cc -O2 -o ha ./*.c'
    SRC_BINS=(ha)
}

# Post-install scripts (_linux_after_<package>, see mod/linux/init.sh).

# _linux_after_bat — Debian and Ubuntu ship bat's binary as batcat (the
# name bat was taken by another package there); links it back as bat in
# the user's ~/.local/bin, which their default ~/.profile puts on PATH.
_linux_after_bat() {
    linux_distro_is debian || return 0
    _linux_run mkdir -p "$HOME/.local/bin" &&
        _linux_run ln -sf /usr/bin/batcat "$HOME/.local/bin/bat"
}

# Settings go into _linux_init_common_setup() here (see mod/linux/init.sh).
