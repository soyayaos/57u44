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

CREATE TABLE IF NOT EXISTS docker_networks (
    subnet     TEXT PRIMARY KEY,
    name       TEXT NOT NULL,
    auto_index INTEGER,
    created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);

CREATE TABLE IF NOT EXISTS docker_containers (
    name       TEXT PRIMARY KEY,
    subnet     TEXT NOT NULL,
    ip         TEXT NOT NULL,
    service    TEXT NOT NULL,
    version    TEXT NOT NULL,
    created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
    UNIQUE (subnet, ip)
);
SQL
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

# --- Tracking of docker networks created via 57u44 --------------------------
#
# Automatically picked subnets are numbered sequentially:
# 10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24, ... (incrementing the third octet).
# A subnet explicitly given by the user is not part of this sequence and
# is stored with auto_index = NULL.

# cache_docker_network_next_auto_index — the next free index in the
# automatic subnet sequence (0 if none has been used yet).
cache_docker_network_next_auto_index() {
    sqlite3 "$CACHE_DB" \
        "SELECT COALESCE(MAX(auto_index), -1) + 1 FROM docker_networks WHERE auto_index IS NOT NULL;"
}

# cache_docker_network_add SUBNET NAME [AUTO_INDEX] — records a created network.
cache_docker_network_add() {
    local subnet name auto_index
    subnet=$(_cache_sql_escape "$1")
    name=$(_cache_sql_escape "$2")
    auto_index="${3:-}"

    if [[ -z "$auto_index" ]]; then
        sqlite3 "$CACHE_DB" "
            INSERT INTO docker_networks (subnet, name, auto_index, created_at)
            VALUES ('$subnet', '$name', NULL, strftime('%s', 'now'));
        "
    else
        sqlite3 "$CACHE_DB" "
            INSERT INTO docker_networks (subnet, name, auto_index, created_at)
            VALUES ('$subnet', '$name', $auto_index, strftime('%s', 'now'));
        "
    fi
}

# cache_docker_network_list — prints "subnet = name" for every known network.
cache_docker_network_list() {
    sqlite3 -separator ' = ' "$CACHE_DB" \
        "SELECT subnet, name FROM docker_networks ORDER BY created_at;"
}

# cache_docker_network_rows — prints "subnet<TAB>name" for every known
# network, ordered by creation time. Meant for machine consumption
# (e.g. building an interactive selection menu).
cache_docker_network_rows() {
    sqlite3 -separator $'\t' "$CACHE_DB" \
        "SELECT subnet, name FROM docker_networks ORDER BY created_at;"
}

# cache_docker_network_subnets — prints just the known subnets, one per
# line (for tab-completion of 'docker network rm').
cache_docker_network_subnets() {
    sqlite3 "$CACHE_DB" "SELECT subnet FROM docker_networks ORDER BY created_at;"
}

# cache_docker_network_del SUBNET — forgets a network (on docker network removal).
cache_docker_network_del() {
    local subnet
    subnet=$(_cache_sql_escape "$1")
    sqlite3 "$CACHE_DB" "DELETE FROM docker_networks WHERE subnet = '$subnet';"
}

# --- Tracking of docker containers installed via 57u44 ----------------------
#
# Every container 57u44 starts gets a fixed IP inside its network, picked
# from that network's free host addresses (network address and the .1
# gateway are skipped) and never reused while the container is tracked.

# _ip_to_int IP — converts an IPv4 address to its 32-bit integer form.
_ip_to_int() {
    local IFS=. a b c d
    read -r a b c d <<<"$1"
    echo $(( (a << 24) + (b << 16) + (c << 8) + d ))
}

# _int_to_ip INT — converts a 32-bit integer back to an IPv4 address.
_int_to_ip() {
    local ip="$1"
    echo "$(( (ip >> 24) & 255 )).$(( (ip >> 16) & 255 )).$(( (ip >> 8) & 255 )).$(( ip & 255 ))"
}

# cache_docker_container_next_free_ip SUBNET — prints the lowest free
# host address in SUBNET that isn't already assigned to a tracked
# container (skipping the network address and the .1 gateway).
cache_docker_container_next_free_ip() {
    local subnet="$1" network_addr mask_bits network_int host_count
    local first_host last_host ip_int candidate
    local -A used_ips=()

    network_addr="${subnet%/*}"
    mask_bits="${subnet##*/}"
    network_int=$(_ip_to_int "$network_addr")
    host_count=$(( 1 << (32 - mask_bits) ))
    first_host=$(( network_int + 2 ))
    last_host=$(( network_int + host_count - 2 ))

    while IFS= read -r candidate; do
        [[ -n "$candidate" ]] && used_ips["$candidate"]=1
    done < <(sqlite3 "$CACHE_DB" \
        "SELECT ip FROM docker_containers WHERE subnet = '$(_cache_sql_escape "$subnet")';")

    for (( ip_int = first_host; ip_int <= last_host; ip_int++ )); do
        candidate=$(_int_to_ip "$ip_int")
        if [[ -z "${used_ips[$candidate]:-}" ]]; then
            printf '%s' "$candidate"
            return 0
        fi
    done

    echo "57u44: no free IP left in $subnet" >&2
    return 1
}

# cache_docker_container_add NAME SUBNET IP SERVICE VERSION — records an
# installed container.
cache_docker_container_add() {
    local name subnet ip service version
    name=$(_cache_sql_escape "$1")
    subnet=$(_cache_sql_escape "$2")
    ip=$(_cache_sql_escape "$3")
    service=$(_cache_sql_escape "$4")
    version=$(_cache_sql_escape "$5")

    sqlite3 "$CACHE_DB" "
        INSERT INTO docker_containers (name, subnet, ip, service, version, created_at)
        VALUES ('$name', '$subnet', '$ip', '$service', '$version', strftime('%s', 'now'));
    "
}

# cache_docker_container_ip NAME — prints the IP recorded for a container.
cache_docker_container_ip() {
    local name
    name=$(_cache_sql_escape "$1")
    sqlite3 "$CACHE_DB" "SELECT ip FROM docker_containers WHERE name = '$name';"
}

# cache_docker_container_service NAME — prints the service (pg, forgejo,
# mattermost, postfix) recorded for a container; nothing if untracked.
cache_docker_container_service() {
    local name
    name=$(_cache_sql_escape "$1")
    sqlite3 "$CACHE_DB" "SELECT service FROM docker_containers WHERE name = '$name';"
}

# cache_docker_container_names — prints every tracked container's name,
# one per line (for tab-completion of 'docker restart').
cache_docker_container_names() {
    sqlite3 "$CACHE_DB" "SELECT name FROM docker_containers ORDER BY created_at;"
}

# cache_docker_container_rows_by_service SUBNET SERVICE — prints
# "name<TAB>ip<TAB>version" for every container of SERVICE tracked on
# SUBNET, ordered by creation time. Meant for machine consumption (e.g.
# building an interactive selection menu, such as picking a PostgreSQL
# instance for another service to use).
cache_docker_container_rows_by_service() {
    local subnet service
    subnet=$(_cache_sql_escape "$1")
    service=$(_cache_sql_escape "$2")
    sqlite3 -separator $'\t' "$CACHE_DB" \
        "SELECT name, ip, version FROM docker_containers WHERE subnet = '$subnet' AND service = '$service' ORDER BY created_at;"
}
