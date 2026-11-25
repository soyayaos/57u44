#!/usr/bin/env bash
# lib/cache.sh — 57u44 settings cache in SQLite.
#
# Storage: $HOME/.cache/57u44/settings.db (a simple key -> value table).
# This module is meant to be `source`d; it prints nothing of its own
# besides the results of the requested operations and errors on stderr.
#
# Usage:
#   source lib/cache.sh
#   cache_init                 # create the dir/db/table if missing
#   cache_set "key" "value"
#   cache_get "key"
#   cache_get_or "key" "default"
#   cache_del "key"
#   cache_list
#   cache_clear
#   cache_schema <<'SQL'       # a module's own tables (see mod/docker/db.sh)
#   CREATE TABLE IF NOT EXISTS ...;
#   SQL

CACHE_DIR="${CACHE_DIR:-$HOME/.cache/57u44}"
CACHE_DB="${CACHE_DB:-$CACHE_DIR/settings.db}"

# _cache_sql_escape STR — escapes single quotes for a SQL literal.
_cache_sql_escape() {
    printf '%s' "${1//\'/\'\'}"
}

# cache_init — creates the cache dir, db file and settings table if missing.
cache_init() {
    if ! command -v sqlite3 >/dev/null 2>&1; then
        echo "57u44: sqlite3 not found, settings cache unavailable" >&2
        return 1
    fi

    mkdir -p "$CACHE_DIR" || {
        echo "57u44: failed to create cache dir $CACHE_DIR" >&2
        return 1
    }

    sqlite3 "$CACHE_DB" <<'SQL'
CREATE TABLE IF NOT EXISTS settings (
    key        TEXT PRIMARY KEY,
    value      TEXT NOT NULL,
    updated_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);
SQL
}

# cache_schema — runs the SQL read from stdin against the cache db. Meant
# for modules that keep tables of their own: they create them with
# CREATE TABLE IF NOT EXISTS at load time (modules are loaded after
# cache_init), so a module's schema lives next to its code.
cache_schema() {
    sqlite3 "$CACHE_DB"
}

# cache_set KEY VALUE — saves (creates or updates) a setting.
cache_set() {
    local key value
    key=$(_cache_sql_escape "$1")
    value=$(_cache_sql_escape "$2")
    sqlite3 "$CACHE_DB" "
        INSERT INTO settings (key, value, updated_at)
        VALUES ('$key', '$value', strftime('%s', 'now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;
    "
}

# cache_get KEY — prints the setting's value (empty if it doesn't exist).
cache_get() {
    local key
    key=$(_cache_sql_escape "$1")
    sqlite3 "$CACHE_DB" "SELECT value FROM settings WHERE key = '$key';"
}

# cache_get_or KEY DEFAULT — like cache_get, but with a fallback value.
cache_get_or() {
    local value
    value=$(cache_get "$1")
    if [[ -z "$value" ]]; then
        printf '%s' "$2"
    else
        printf '%s' "$value"
    fi
}

# cache_del KEY — deletes a setting.
cache_del() {
    local key
    key=$(_cache_sql_escape "$1")
    sqlite3 "$CACHE_DB" "DELETE FROM settings WHERE key = '$key';"
}

# cache_list — prints all settings as "key = value".
cache_list() {
    sqlite3 -separator ' = ' "$CACHE_DB" "SELECT key, value FROM settings ORDER BY key;"
}

# cache_keys — prints just the setting keys, one per line (for
# tab-completion of 'get'/'del').
cache_keys() {
    sqlite3 "$CACHE_DB" "SELECT key FROM settings ORDER BY key;"
}

# cache_clear — deletes all settings (the table itself stays).
cache_clear() {
    sqlite3 "$CACHE_DB" "DELETE FROM settings;"
}
