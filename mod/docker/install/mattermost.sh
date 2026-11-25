#!/usr/bin/env bash
# mod/docker/install/mattermost.sh — 57u44 `docker install mattermost`:
# Mattermost Team Edition on PostgreSQL (mod/docker/install/pg.sh).

DOCKER_MATTERMOST_DEFAULT_VERSION=11

# _docker_mattermost_published_ports — the host ports every mattermost
# container publishes (see _docker_service_published_ports): the calls
# plugin needs its RTC port reachable straight from clients, since WebRTC
# media is UDP (TCP as fallback) and doesn't go through the HTTP reverse
# proxy that serves the rest of the app.
_docker_mattermost_published_ports() {
    printf '%s\n' 8443:8443/udp 8443:8443/tcp
}

# docker_install_mattermost [VERSION] — installs Mattermost Team Edition
# (default version 11; STRICTLY the -team-edition image, never the
# Enterprise one: mattermost/mattermost-team-edition) on a network
# chosen interactively, wired to a PostgreSQL instance also chosen
# interactively, with a fixed free IP and persistent data under
# tmp/docker/<NETWORK>/<CONTAINER_NAME>.
#
# VERSION is a bare major version (e.g. 11); Docker Hub has no plain
# "11" tag for this image, so it's mapped to the "release-<VERSION>"
# tag, which tracks the latest build of that major version.
#
# Unlike docker_install_pg/docker_install_forgejo, this doesn't create
# an admin account: the team-edition image ships no shell and no
# "user create" CLI (its `mattermost` binary only has server/db/
# export/import/jobserver) — Mattermost's own model is that the first
# person to sign up through the web UI becomes the system admin.
docker_install_mattermost() {
    local version="${1:-$DOCKER_MATTERMOST_DEFAULT_VERSION}"
    local network_subnet network_name name ip data_dir
    local pg_name pg_ip pg_password db_name db_exists image_tag spec
    local -a custom_env_args=() port_args=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    _docker_prompt_network network_subnet network_name || return 1

    name="57u44_mattermost_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    _docker_prompt_pg_instance "$network_subnet" "$network_name" pg_name pg_ip || return 1

    pg_password=$(cache_get "docker/container/$pg_name/postgres_password")
    if [[ -z "$pg_password" ]]; then
        echo "57u44: no stored password for $pg_name, cannot configure mattermost" >&2
        return 1
    fi

    _docker_wait_pg_ready "$pg_name" || return 1

    db_name="mattermost"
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
    mkdir -p "$data_dir"/{data,logs,config,plugins,client-plugins} || {
        echo "57u44: failed to create data dirs under $data_dir" >&2
        return 1
    }

    # The team-edition image has no shell and no root-then-drop-privileges
    # entrypoint (unlike postgres/forgejo), so it never fixes up bind-mount
    # ownership itself; it runs directly as its baked-in "mattermost"
    # user (uid:gid 2000:2000) and would otherwise get "permission
    # denied" writing to host-owned directories.
    if ! docker run --rm -v "$data_dir:/data" alpine chown -R 2000:2000 /data >/dev/null; then
        echo "57u44: failed to chown data dirs under $data_dir for mattermost (uid 2000)" >&2
        return 1
    fi

    image_tag="release-${version}"
    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")
    while IFS= read -r spec; do
        [[ -n "$spec" ]] && port_args+=(-p "$spec")
    done < <(_docker_service_published_ports mattermost)

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        "${port_args[@]}" \
        -e MM_SQLSETTINGS_DRIVERNAME=postgres \
        -e MM_SQLSETTINGS_DATASOURCE="postgres://postgres:$pg_password@$pg_ip:5432/$db_name?sslmode=disable&connect_timeout=10" \
        -e MM_SERVICESETTINGS_SITEURL="http://$ip:8065" \
        "${custom_env_args[@]}" \
        -v "$data_dir/data:/mattermost/data" \
        -v "$data_dir/logs:/mattermost/logs" \
        -v "$data_dir/config:/mattermost/config" \
        -v "$data_dir/plugins:/mattermost/plugins" \
        -v "$data_dir/client-plugins:/mattermost/client/plugins" \
        "mattermost/mattermost-team-edition:$image_tag" >/dev/null
    then
        echo "57u44: failed to start $name" >&2
        return 1
    fi

    cache_docker_container_add "$name" "$network_subnet" "$ip" "mattermost" "$version"

    echo "installed $name on $network_name ($ip), database $db_name on $pg_name ($pg_ip)"
    echo "open http://$ip:8065 and sign up — the first account created becomes the Mattermost system admin"
}

cmd_register "docker install mattermost" docker_install_mattermost "[version]" \
    "install Mattermost Team Edition (asks which network and PostgreSQL instance)"
