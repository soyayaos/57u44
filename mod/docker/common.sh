#!/usr/bin/env bash
# mod/docker/common.sh — 57u44 helpers shared by the docker commands
# (mod/docker/*.sh) and service installers (mod/docker/install/*.sh):
# CIDR handling, per-container data dirs, interactive network choice,
# custom .env variables and published ports.
#
# Networks and containers created via 57u44 are tracked in the cache db
# (mod/docker/db.sh).

DOCKER_NETWORK_AUTO_PREFIX=24   # default mask for auto subnets and when
                                 # the user gives an IP without a mask

# Root directory for docker containers' persistent data, laid out as
# tmp/docker/<NETWORK>/<CONTAINER_NAME>. tmp/ lives at the project root
# and is gitignored.
DOCKER_DATA_ROOT="${DOCKER_DATA_ROOT:-$ROOT_DIR/tmp/docker}"

# .env at the project root holds custom per-container variables, one per
# line as "<CONTAINER_NAME>_<KEY>=<VALUE>" (e.g.
# 57u44_mattermost_11_MAX_TOKENS=123). See _docker_custom_env_args.
DOCKER_ENV_FILE="${DOCKER_ENV_FILE:-$ROOT_DIR/.env}"

# _ipv4_cidr_valid CIDR — checks that the string is IPv4[/mask]
# with octets 0-255 and mask 0-32.
_ipv4_cidr_valid() {
    local input="$1" cidr mask o1 o2 o3 o4 o

    if [[ "$input" == */* ]]; then
        cidr="${input%%/*}"
        mask="${input##*/}"
    else
        cidr="$input"
        mask=""
    fi

    IFS='.' read -r o1 o2 o3 o4 <<<"$cidr"
    for o in "$o1" "$o2" "$o3" "$o4"; do
        [[ "$o" =~ ^[0-9]{1,3}$ ]] || return 1
        (( o >= 0 && o <= 255 )) || return 1
    done

    if [[ -n "$mask" ]]; then
        [[ "$mask" =~ ^[0-9]{1,2}$ ]] || return 1
        (( mask >= 0 && mask <= 32 )) || return 1
    fi

    return 0
}

# _docker_normalize_cidr CIDR — validates CIDR and appends the default
# mask (/24) if none was given. Prints the normalized subnet.
_docker_normalize_cidr() {
    local requested="$1"

    _ipv4_cidr_valid "$requested" || return 1

    if [[ "$requested" == */* ]]; then
        printf '%s' "$requested"
    else
        printf '%s' "$requested/$DOCKER_NETWORK_AUTO_PREFIX"
    fi
}

# _fs_safe STR — replaces "/" with "_" so a value can be used as a single
# path component (network names and subnets contain a "/").
_fs_safe() {
    printf '%s' "${1//\//_}"
}

# docker_container_data_dir NETWORK CONTAINER_NAME — path where a
# container's persistent data is stored: tmp/docker/<NETWORK>/<CONTAINER_NAME>.
# Creates the directory on demand (only when a container actually needs
# persistent storage) and prints its path.
docker_container_data_dir() {
    local network="$1" container="$2" dir
    dir="$DOCKER_DATA_ROOT/$(_fs_safe "$network")/$(_fs_safe "$container")"
    mkdir -p "$dir" || {
        echo "57u44: failed to create data dir $dir" >&2
        return 1
    }
    printf '%s' "$dir"
}

# _docker_prompt_network SUBNET_VAR NAME_VAR — every 'install' command asks
# which known network the service should run on; the chosen subnet and
# network name are stored in the caller's variables (given by name).
_docker_prompt_network() {
    local -n _subnet_out="$1"
    local -n _name_out="$2"
    local -a subnets=() names=()
    local subnet name i choice

    while IFS=$'\t' read -r subnet name; do
        [[ -n "$subnet" ]] || continue
        subnets+=("$subnet")
        names+=("$name")
    done < <(cache_docker_network_rows)

    if (( ${#subnets[@]} == 0 )); then
        echo "57u44: no docker networks yet, run 'docker network new' first" >&2
        return 1
    fi

    echo "Which network should the service run on?" >&2
    for i in "${!subnets[@]}"; do
        printf '  %d) %s (%s)\n' "$((i + 1))" "${names[$i]}" "${subnets[$i]}" >&2
    done

    read -r -p "network [1-${#subnets[@]}]: " choice
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#subnets[@]} )); then
        echo "57u44: invalid choice" >&2
        return 1
    fi

    _subnet_out="${subnets[$((choice - 1))]}"
    _name_out="${names[$((choice - 1))]}"
}

# _docker_random_password [LENGTH] — prints a random password for a new
# service's root/superuser account (default 36 characters).
_docker_random_password() {
    local length="${1:-36}"
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex "$length" | head -c "$length"
    else
        tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$length"
    fi
}

# _docker_custom_env_args CONTAINER_NAME — reads DOCKER_ENV_FILE (.env at
# the project root) and, for every line "<CONTAINER_NAME>_<KEY>=<VALUE>",
# prints a NUL-separated "-e" "<KEY>=<VALUE>" pair with the container-name
# prefix stripped — meant to be spliced into a `docker run` invocation via
#   local -a custom_env_args=()
#   mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")
#   docker run ... "${custom_env_args[@]}" ...
# so that e.g. 57u44_mattermost_11_MAX_TOKENS=123 in .env becomes
# -e MAX_TOKENS=123 for the container named 57u44_mattermost_11. Blank
# lines and lines starting with "#" are ignored; a line whose key doesn't
# start with "<CONTAINER_NAME>_" is skipped (it belongs to another
# container). Prints nothing if DOCKER_ENV_FILE doesn't exist.
_docker_custom_env_args() {
    local container="$1" prefix="${1}_" line key value

    [[ -f "$DOCKER_ENV_FILE" ]] || return 0

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == *=* ]] || continue

        key="${line%%=*}"
        value="${line#*=}"

        [[ "$key" == "$prefix"* ]] || continue

        printf '%s\0' "-e"
        printf '%s\0' "${key#"$prefix"}=${value}"
    done < "$DOCKER_ENV_FILE"
}

# _docker_service_published_ports SERVICE — prints, one per line as
# HOST:CONTAINER/PROTO, the ports every container of SERVICE must
# publish on the host. Used both when installing and when recreating on
# restart, so a port added there reaches already-installed containers.
#
# A service declares its ports in its own installer file by defining
# _docker_<SERVICE>_published_ports (see mod/docker/install/mattermost.sh);
# a service without that function publishes nothing.
_docker_service_published_ports() {
    local fn="_docker_${1:-}_published_ports"
    [[ -n "${1:-}" ]] && declare -F "$fn" >/dev/null && "$fn"
    return 0
}

# _docker_container_ip CONTAINER NETWORK — prints CONTAINER's IPv4
# address on NETWORK, preferring the live runtime IPAddress and falling
# back to IPAMConfig.IPv4Address (which persists while the container is
# stopped). Prints nothing if no IP is assigned.
#
# Uses `json` in the Go template because Docker 29+ stores IP addresses
# as netip.Addr whose default stringification for an unset address is
# "invalid IP", whereas JSON serialization yields "".
_docker_container_ip() {
    local container="$1" network="$2" line ip=""

    while IFS= read -r line; do
        line="${line%\"}"
        line="${line#\"}"
        [[ -n "$line" && "$line" != "null" ]] || continue
        ip="$line"
        break
    done < <(docker inspect --format "{{with (index .NetworkSettings.Networks \"$network\")}}{{json .IPAddress}}{{\"\n\"}}{{if .IPAMConfig}}{{json .IPAMConfig.IPv4Address}}{{end}}{{end}}" "$container" 2>/dev/null)

    [[ -n "$ip" ]] && printf '%s' "$ip"
    return 0
}
