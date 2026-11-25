#!/usr/bin/env bash
# mod/docker/install/forgejo.sh — 57u44 `docker install forgejo`: Forgejo
# on PostgreSQL (mod/docker/install/pg.sh).

DOCKER_FORGEJO_DEFAULT_VERSION=16
DOCKER_FORGEJO_ADMIN_USERNAME=root   # "admin" is a reserved username in forgejo/gitea
DOCKER_FORGEJO_ADMIN_EMAIL=admin@57u44.local

# _docker_wait_forgejo_ready NAME [TIMEOUT_SECONDS] — waits until the
# Forgejo container NAME has finished its database migrations and its
# admin CLI is usable (default timeout 30s).
_docker_wait_forgejo_ready() {
    local name="$1" timeout="${2:-30}" i

    for (( i = 0; i < timeout; i++ )); do
        docker exec -u git "$name" forgejo admin user list >/dev/null 2>&1 && return 0
        sleep 1
    done

    echo "57u44: $name did not become ready within ${timeout}s" >&2
    return 1
}

# docker_install_forgejo [VERSION] — installs Forgejo (default version
# 16) on a network chosen interactively, wired to a PostgreSQL instance
# also chosen interactively (existing on that network, or a freshly
# created one), with a fixed free IP and persistent data under
# tmp/docker/<NETWORK>/<CONTAINER_NAME>.
docker_install_forgejo() {
    local version="${1:-$DOCKER_FORGEJO_DEFAULT_VERSION}"
    local network_subnet network_name name ip data_dir
    local pg_name pg_ip pg_password db_name db_exists admin_password
    local -a custom_env_args=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    _docker_prompt_network network_subnet network_name || return 1

    name="57u44_forgejo_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    _docker_prompt_pg_instance "$network_subnet" "$network_name" pg_name pg_ip || return 1

    pg_password=$(cache_get "docker/container/$pg_name/postgres_password")
    if [[ -z "$pg_password" ]]; then
        echo "57u44: no stored password for $pg_name, cannot configure forgejo" >&2
        return 1
    fi

    _docker_wait_pg_ready "$pg_name" || return 1

    db_name="forgejo"
    db_exists=$(docker exec "$pg_name" psql -U postgres -tAc \
        "SELECT 1 FROM pg_database WHERE datname = '$db_name'" 2>/dev/null)
    if [[ "$db_exists" != "1" ]]; then
        if ! docker exec "$pg_name" psql -U postgres -c "CREATE DATABASE $db_name" >/dev/null; then
            echo "57u44: failed to create database $db_name on $pg_name" >&2
            return 1
        fi
    fi

    ip=$(cache_docker_container_next_free_ip "$network_subnet") || return 1
    data_dir=$(docker_container_data_dir "$network_name" "$name") || return 1
    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        -e GITEA__database__DB_TYPE=postgres \
        -e GITEA__database__HOST="$pg_ip:5432" \
        -e GITEA__database__NAME="$db_name" \
        -e GITEA__database__USER=postgres \
        -e GITEA__database__PASSWD="$pg_password" \
        -e GITEA__security__INSTALL_LOCK=true \
        "${custom_env_args[@]}" \
        -v "$data_dir:/data" \
        "codeberg.org/forgejo/forgejo:$version" >/dev/null
    then
        echo "57u44: failed to start $name" >&2
        return 1
    fi

    cache_docker_container_add "$name" "$network_subnet" "$ip" "forgejo" "$version"

    _docker_wait_forgejo_ready "$name" || return 1

    admin_password=$(_docker_random_password)
    if ! docker exec -u git "$name" forgejo admin user create \
        --username "$DOCKER_FORGEJO_ADMIN_USERNAME" \
        --password "$admin_password" \
        --email "$DOCKER_FORGEJO_ADMIN_EMAIL" \
        --admin >/dev/null
    then
        echo "57u44: failed to create admin user for $name" >&2
        return 1
    fi

    cache_set "docker/container/$name/admin_username" "$DOCKER_FORGEJO_ADMIN_USERNAME"
    cache_set "docker/container/$name/admin_password" "$admin_password"

    echo "installed $name on $network_name ($ip), database $db_name on $pg_name ($pg_ip)"
    echo "forgejo admin: $DOCKER_FORGEJO_ADMIN_USERNAME / $admin_password (saved as setting docker/container/$name/admin_password)"
}

cmd_register "docker install forgejo" docker_install_forgejo "[version]" \
    "install Forgejo (asks which network and PostgreSQL instance)"
