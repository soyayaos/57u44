#!/usr/bin/env bash
# mod/fs/dumpe2fs.sh — 57u44 `fs dumpe2fs watch`: how far ext4's lazy
# inode table initialization has got on every ext4 partition.
#
# mkfs.ext4 leaves the inode tables unzeroed by default (lazy_itable_init)
# and the kernel's ext4lazyinit thread zeroes them in the background once
# the filesystem is mounted, flagging each finished block group as
# ITABLE_ZEROED. dumpe2fs prints one "Group N: ..." line per block group
# with its flags, so done/total of those lines is the progress. Only lines
# with a number after "Group" count: the superblock header above them has
# a "Group descriptor size:" line too.
#
# Requires dumpe2fs (e2fsprogs), lsblk (util-linux), watch (procps) and
# root rights (sudo) to read the block devices.

FS_DUMPE2FS_INTERVAL="${FS_DUMPE2FS_INTERVAL:-2}"   # seconds between refreshes

# _fs_dumpe2fs_table — prints one row per ext4 partition: PARTITION,
# GROUPS (block groups in all), DONE (those flagged ITABLE_ZEROED); "?"
# in both columns when dumpe2fs can't read the partition. Runs under
# watch in a fresh `bash -c`, as root: it must use nothing defined
# elsewhere in 57u44.
_fs_dumpe2fs_table() {
    local dev counts row groups zeroed width=9
    local -a devs rows=()

    # Ext4 only: ext2/ext3 have no lazy init, so their groups never get
    # the flag. A device with several parents (e.g. on RAID members) is
    # listed by lsblk once per parent, hence the dedup.
    mapfile -t devs < <(lsblk -nrpo NAME,FSTYPE | awk '$2 == "ext4" && !seen[$1]++ {print $1}')

    printf 'inode tables zeroed per ext4 block group, every %ss   %s\n\n' "$1" "$(date +%T)"
    if (( ${#devs[@]} == 0 )); then
        echo "no ext4 partitions"
        return 0
    fi

    for dev in "${devs[@]}"; do
        counts=$(dumpe2fs "$dev" 2>/dev/null |
            awk '/^Group [0-9]/ {n++; if (/ITABLE_ZEROED/) z++} END {if (n) print n, z + 0}')
        rows+=("$dev ${counts:-? ?}")
        (( ${#dev} > width )) && width=${#dev}
    done

    printf '%-*s  %8s  %8s\n' "$width" PARTITION GROUPS DONE
    for row in "${rows[@]}"; do
        read -r dev groups zeroed <<<"$row"
        printf '%-*s  %8s  %8s\n' "$width" "$dev" "$groups" "$zeroed"
    done
}

# fs_dumpe2fs_watch — shows the ITABLE_ZEROED progress table of every
# ext4 partition, refreshed by watch every FS_DUMPE2FS_INTERVAL seconds
# until Ctrl+C. The whole watch runs under one sudo, so the password is
# asked once, before the screen is taken over, and never expires midway.
fs_dumpe2fs_watch() {
    local tool script
    local -a root=()

    if (( $# )); then
        echo "usage: fs dumpe2fs watch" >&2
        return 1
    fi

    # dumpe2fs lives in /sbin, which isn't on a normal user's PATH on
    # Debian; sudo's secure_path finds it there.
    for tool in watch lsblk dumpe2fs; do
        if ! PATH="$PATH:/usr/sbin:/sbin" command -v "$tool" >/dev/null 2>&1; then
            echo "57u44: $tool not found" >&2
            return 1
        fi
    done

    if (( EUID != 0 )); then
        if ! command -v sudo >/dev/null 2>&1; then
            echo "57u44: root rights needed to read the partitions: run 57u44 as root or install sudo" >&2
            return 1
        fi
        root=(sudo)
    fi

    # watch's own title would be this whole script, so it's turned off
    # (-t) and the table prints its own title line.
    script="$(declare -f _fs_dumpe2fs_table); _fs_dumpe2fs_table $FS_DUMPE2FS_INTERVAL"
    "${root[@]}" watch -t -n "$FS_DUMPE2FS_INTERVAL" -x bash -c "$script"
}

cmd_register "fs dumpe2fs watch" fs_dumpe2fs_watch "" "watch ext4 inode table zeroing (ITABLE_ZEROED groups) per partition"
