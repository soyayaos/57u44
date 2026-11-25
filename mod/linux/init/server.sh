#!/usr/bin/env bash
# mod/linux/init/server.sh — 57u44 `linux init server`: packages and
# settings of a server, on top of the common profile.
# Package list format and the setup hook: mod/linux/init.sh.

# _linux_init_server_packages — the profile's package list.
_linux_init_server_packages() {
    cat <<'LIST'
# NAME [KEY=NAME[,NAME...]]... [only=KEY,...] [if=CONDITION] — see mod/linux/init.sh
LIST
}

# Settings go into _linux_init_server_setup() here (see mod/linux/init.sh).
