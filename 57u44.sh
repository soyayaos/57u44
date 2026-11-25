#!/usr/bin/env bash
# 57u44 — entry point.
#
# Initializes the settings cache in SQLite ($HOME/.cache/57u44/settings.db,
# see lib/cache.sh), loads every command module under mod/ and starts the
# REPL (lib/repl.sh).
#
# Layout:
#   lib/   core: settings cache, command registry, REPL
#   mod/   commands, in subfolders by topic (mod/docker/install/pg.sh, ...)
#
# Adding a command means adding (or extending) a file under mod/ that
# defines the command's function and registers it with cmd_register
# (see lib/cmd.sh); this file and the REPL never need to change.
#
# Every *.sh file under mod/ is sourced as a module, in path order, after
# the cache is initialized (so a module may create its own tables with
# cache_schema at load time). Scripts that are not modules (e.g. files
# mounted into containers) belong outside mod/, as in docker/.

set -uo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
MOD_DIR="$ROOT_DIR/mod"

# shellcheck source=lib/cache.sh
source "$ROOT_DIR/lib/cache.sh"
# shellcheck source=lib/cmd.sh
source "$ROOT_DIR/lib/cmd.sh"
# shellcheck source=lib/repl.sh
source "$ROOT_DIR/lib/repl.sh"

cache_init || exit 1

# Sourced here at the top level, not from inside a function, so that a
# module's own `declare`d variables and arrays stay global.
mapfile -d '' _mod_files < <(find "$MOD_DIR" -type f -name '*.sh' -print0 | LC_ALL=C sort -z)
for _mod_file in "${_mod_files[@]}"; do
    # shellcheck source=/dev/null
    source "$_mod_file" || echo "57u44: module ${_mod_file#"$ROOT_DIR/"} failed to load" >&2
done
unset _mod_files _mod_file

repl_run
