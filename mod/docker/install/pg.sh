#!/usr/bin/env bash
# mod/docker/install/pg.sh — 57u44 `docker install pg`: PostgreSQL, also
# provisioned on demand by the installers of services that need a
# database (see _docker_prompt_pg_instance).

DOCKER_PG_DEFAULT_VERSION=18

# _docker_wait_pg_ready NAME [TIMEOUT_SECONDS] — waits until the
# PostgreSQL container NAME accepts connections (default timeout 30s).
# A no-op delay if it's already ready.
_docker_wait_pg_ready() {
    local name="$1" timeout="${2:-30}" i

    for (( i = 0; i < timeout; i++ )); do
        docker exec "$name" pg_isready -U postgres >/dev/null 2>&1 && return 0
        sleep 1
    done

    echo "57u44: $name did not become ready within ${timeout}s" >&2
    return 1
}

# _docker_install_pg_on NETWORK_SUBNET NETWORK_NAME VERSION — the actual
# PostgreSQL install, on a network already chosen by the caller (no
# prompt). Used both by docker_install_pg and by other installers that
# need to provision a PostgreSQL instance for themselves on the network
# they were given.
_docker_install_pg_on() {
    local network_subnet="$1" network_name="$2" version="$3"
    local name ip data_dir password data_mount
    local -a custom_env_args=()

    name="57u44_pg_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    ip=$(cache_docker_container_next_free_ip "$network_subnet") || return 1
    data_dir=$(docker_container_data_dir "$network_name" "$name") || return 1
    password=$(_docker_random_password)
    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    # Since postgres:18, the image expects the volume at
    # /var/lib/postgresql (it manages a major-version subdirectory
    # itself for pg_ctlcluster-style upgrades); older images expect it
    # at /var/lib/postgresql/data.
    if (( ${version%%.*} >= 18 )); then
        data_mount="/var/lib/postgresql"
    else
        data_mount="/var/lib/postgresql/data"
    fi

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        -e POSTGRES_PASSWORD="$password" \
        "${custom_env_args[@]}" \
        -v "$data_dir:$data_mount" \
        "postgres:$version" >/dev/null
    then
        echo "57u44: failed to start $name" >&2
        return 1
    fi

    cache_docker_container_add "$name" "$network_subnet" "$ip" "pg" "$version"
    cache_set "docker/container/$name/postgres_password" "$password"

    echo "installed $name on $network_name ($ip)"
    echo "postgres password: $password (saved as setting docker/container/$name/postgres_password)"
}

# docker_install_pg [VERSION] — installs PostgreSQL (default version 18)
# on a network chosen interactively, with a fixed free IP and persistent
# data under tmp/docker/<NETWORK>/<CONTAINER_NAME>.
docker_install_pg() {
    local version="${1:-$DOCKER_PG_DEFAULT_VERSION}"
    local network_subnet network_name

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    _docker_prompt_network network_subnet network_name || return 1
    _docker_install_pg_on "$network_subnet" "$network_name" "$version"
}

# _docker_prompt_pg_instance NETWORK_SUBNET NETWORK_NAME NAME_VAR IP_VAR —
# every installer that depends on PostgreSQL always asks which instance
# on NETWORK_SUBNET to use: lists the ones already there, plus an option
# to create a new one on the same network. The chosen (or newly created)
# instance's name and IP are stored in the caller's variables (given by
# name).
_docker_prompt_pg_instance() {
    local network_subnet="$1" network_name="$2"
    local -n _pg_name_out="$3"
    local -n _pg_ip_out="$4"
    local -a names=() ips=() versions=()
    local name ip version i choice create_choice new_version

    while IFS=$'\t' read -r name ip version; do
        [[ -n "$name" ]] || continue
        names+=("$name")
        ips+=("$ip")
        versions+=("$version")
    done < <(cache_docker_container_rows_by_service "$network_subnet" pg)

    create_choice=$(( ${#names[@]} + 1 ))

    echo "Which PostgreSQL instance should this service use?" >&2
    for i in "${!names[@]}"; do
        printf '  %d) %s (%s, v%s)\n' "$((i + 1))" "${names[$i]}" "${ips[$i]}" "${versions[$i]}" >&2
    done
    printf '  %d) create a new PostgreSQL instance\n' "$create_choice" >&2

    read -r -p "postgres [1-$create_choice]: " choice
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > create_choice )); then
        echo "57u44: invalid choice" >&2
        return 1
    fi

    if (( choice == create_choice )); then
        read -r -p "postgres version [$DOCKER_PG_DEFAULT_VERSION]: " new_version
        new_version="${new_version:-$DOCKER_PG_DEFAULT_VERSION}"
        _docker_install_pg_on "$network_subnet" "$network_name" "$new_version" || return 1
        _pg_name_out="57u44_pg_${new_version}"
        _pg_ip_out=$(cache_docker_container_ip "$_pg_name_out")
        return 0
    fi

    _pg_name_out="${names[$((choice - 1))]}"
    _pg_ip_out="${ips[$((choice - 1))]}"
}

cmd_register "docker install pg" docker_install_pg "[version]" \
    "install PostgreSQL (asks which network, picks a fixed free IP)"
