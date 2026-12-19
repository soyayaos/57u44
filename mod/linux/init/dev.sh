#!/usr/bin/env bash
# mod/linux/init/dev.sh — 57u44 `linux init dev`: packages and settings
# for software development, on top of the common profile; combine it with
# the machine's own profile (`linux init workstation dev`).
# Package list format and the setup hook: mod/linux/init.sh.

# _linux_init_dev_packages — the profile's package list.
_linux_init_dev_packages() {
    cat <<'LIST'
# NAME [KEY=NAME[,NAME...]]... [only=KEY,...] [if=CONDITION] — see mod/linux/init.sh
build-essential  fedora=gcc,gcc-c++,make  arch=base-devel  suse=gcc,gcc-c++,make  alpine=build-base
gdb
jq
make
subversion
strace
pkg-config       fedora=pkgconf-pkg-config  arch=pkgconf  alpine=pkgconf
uchardet
gawk
mawk             arch=-
exiftool         debian=libimage-exiftool-perl  fedora=perl-Image-ExifTool  arch=perl-image-exiftool
imagemagick      fedora=ImageMagick  suse=ImageMagick
libxml2-utils    fedora=libxml2  arch=libxml2  suse=libxml2-tools
linux-perf       ubuntu=linux-tools-generic  fedora=perf  arch=perf  suse=perf  alpine=perf
ltrace
hyperfine        debian=https://github.com/sharkdp/hyperfine/releases/download/v2.0.0/hyperfine_2.0.0_{arch}.deb
kcov             rhel=-  centos=-  alpine=-
LIST
}

# Settings go into _linux_init_dev_setup() here (see mod/linux/init.sh).
