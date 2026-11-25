#!/usr/bin/env bash
# mod/settings/settings.sh — 57u44 commands to view/edit the settings
# cache (lib/cache.sh): set, get, del, list, clear.

# _settings_set KEY VALUE... — saves a setting; the value is the rest of
# the line, its words joined with single spaces.
_settings_set() {
    if [[ -z "${1:-}" ]]; then
        echo "usage: set <key> <value...>" >&2
        return 1
    fi
    cache_set "$1" "${*:2}"
}

# _settings_get KEY — shows a setting's value.
_settings_get() {
    if [[ -z "${1:-}" ]]; then
        echo "usage: get <key>" >&2
        return 1
    fi
    cache_get "$1"
}

# _settings_del KEY — deletes a setting.
_settings_del() {
    if [[ -z "${1:-}" ]]; then
        echo "usage: del <key>" >&2
        return 1
    fi
    cache_del "$1"
}

cmd_register set   _settings_set "<key> <value...>" "save a setting"
cmd_register get   _settings_get "<key>"            "show a value"
cmd_register del   _settings_del "<key>"            "delete a setting"
cmd_register list  cache_list    ""                 "show all settings"
cmd_register clear cache_clear   ""                 "delete all settings"
cmd_complete get cache_keys 1
cmd_complete del cache_keys 1
