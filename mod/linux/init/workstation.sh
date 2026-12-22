#!/usr/bin/env bash
# mod/linux/init/workstation.sh — 57u44 `linux init workstation`:
# packages and settings of a workstation, on top of the common profile.
# Package list format and the setup hook: mod/linux/init.sh.

# _linux_init_workstation_packages — the profile's package list.
_linux_init_workstation_packages() {
    cat <<'LIST'
# NAME [KEY=NAME[,NAME...]]... [only=KEY,...] [if=CONDITION] — see mod/linux/init.sh
xfce4-clipman    if=xfce  fedora=xfce4-clipman-plugin  arch=xfce4-clipman-plugin  suse=xfce4-clipman-plugin  alpine=xfce4-clipman-plugin
fakesteak        from=source
LIST
}

# Recipes of packages built from source (_linux_src_<package>, see
# mod/linux/build.sh).

# _linux_src_fakesteak — fakesteak, the Matrix "digital rain" in the
# terminal (https://github.com/domsson/fakesteak): a single C file that
# needs only libc, so a C compiler, make and the libc headers build it and
# nothing is needed to run it. Pinned to the newest commit (2025-11-26):
# the last tag, v0.2.4, is from 2020 and lacks the later code cleanup and
# makefile fixes; everything after them is README changes.
# shellcheck disable=SC2034,SC2016  # read by linux_src_build; SRC_BUILD runs in the build
_linux_src_fakesteak() {
    SRC_GIT=https://github.com/domsson/fakesteak
    SRC_REF=5a9b61e478ec437b6d1462eaf2cfee4bd92afaaa
    SRC_DEPS=(
        gcc
        make
        'libc6-dev  fedora=glibc-devel  arch=-  suse=glibc-devel  alpine=musl-dev'
    )
    SRC_BUILD='make -j"$(nproc)"'
    SRC_BINS=(bin/fakesteak)
}

# _linux_init_workstation_setup — workstation settings applied after the
# packages are installed.
_linux_init_workstation_setup() {
    local rc=0 st

    st=0
    _linux_require_cmd locale-gen "locales fedora=- suse=- alpine=-" "locale-gen en_GB.UTF-8" || st=$?
    if (( st == 0 )); then
        _linux_root locale-gen en_GB.UTF-8 || rc=1
    elif (( st != 2 )); then
        rc=1
    fi

    st=0
    _linux_require_cmd localectl "systemd alpine=-" "localectl set-locale LC_TIME=en_GB.UTF-8" || st=$?
    if (( st == 0 )); then
        _linux_root localectl set-locale LC_TIME=en_GB.UTF-8 || rc=1
    elif (( st != 2 )); then
        rc=1
    fi

    return "$rc"
}
