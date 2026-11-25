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

# Settings go into _linux_init_workstation_setup() here (see mod/linux/init.sh).
