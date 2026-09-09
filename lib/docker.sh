#!/usr/bin/env bash
# lib/docker.sh — 57u44 docker network management.
#
# Requires lib/cache.sh to be sourced (used for subnet numbering and
# tracking already-created networks).

DOCKER_NETWORK_AUTO_PREFIX=24   # default mask for auto subnets and when
                                 # the user gives an IP without a mask

# Root directory for docker containers' persistent data, laid out as
# tmp/docker/<NETWORK>/<CONTAINER_NAME>. tmp/ lives at the project root
# (one level above lib/) and is gitignored.
_DOCKER_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
DOCKER_DATA_ROOT="${DOCKER_DATA_ROOT:-$(cd -- "$_DOCKER_LIB_DIR/.." >/dev/null 2>&1 && pwd -P)/tmp/docker}"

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

# docker_network_new [CIDR] — creates the docker network 57u44_network_<CIDR>.
#
# If CIDR is not given explicitly, the next subnet from the automatic
# sequence 10.0.N.0/24 is used (see cache_docker_network_next_auto_index).
# If CIDR is given without a mask, the default mask (/24) is appended.
docker_network_new() {
    local requested="${1:-}" subnet auto_index name

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if [[ -n "$requested" ]]; then
        if ! subnet=$(_docker_normalize_cidr "$requested"); then
            echo "57u44: invalid CIDR: $requested" >&2
            return 1
        fi
        auto_index=""
    else
        auto_index=$(cache_docker_network_next_auto_index)
        subnet="10.0.${auto_index}.0/${DOCKER_NETWORK_AUTO_PREFIX}"
    fi

    name="57u44_network_${subnet}"

    if ! docker network create --subnet "$subnet" "$name" >/dev/null; then
        echo "57u44: failed to create network $name (subnet $subnet)" >&2
        return 1
    fi

    cache_docker_network_add "$subnet" "$name" "$auto_index"
    echo "created network $name (subnet $subnet)"
}

# docker_network_rm CIDR — removes the docker network 57u44_network_<CIDR>
# and forgets it in the cache. CIDR without a mask gets the default mask
# (/24) appended, same normalization as docker_network_new.
docker_network_rm() {
    local requested="${1:-}" subnet name

    if [[ -z "$requested" ]]; then
        echo "usage: docker network rm <CIDR>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! subnet=$(_docker_normalize_cidr "$requested"); then
        echo "57u44: invalid CIDR: $requested" >&2
        return 1
    fi

    name="57u44_network_${subnet}"

    if ! docker network rm "$name" >/dev/null; then
        echo "57u44: failed to remove network $name (subnet $subnet)" >&2
        return 1
    fi

    cache_docker_network_del "$subnet"
    echo "removed network $name (subnet $subnet)"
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

    name="57u44_pg_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    ip=$(cache_docker_container_next_free_ip "$network_subnet") || return 1
    data_dir=$(docker_container_data_dir "$network_name" "$name") || return 1
    password=$(_docker_random_password)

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

DOCKER_MATTERMOST_DEFAULT_VERSION=11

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
    local pg_name pg_ip pg_password db_name db_exists image_tag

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

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        -e MM_SQLSETTINGS_DRIVERNAME=postgres \
        -e MM_SQLSETTINGS_DATASOURCE="postgres://postgres:$pg_password@$pg_ip:5432/$db_name?sslmode=disable&connect_timeout=10" \
        -e MM_SERVICESETTINGS_SITEURL="http://$ip:8065" \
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

# docker_install SERVICE [ARGS...] — dispatches to a per-service installer.
docker_install() {
    local service="${1:-}"
    [[ $# -gt 0 ]] && shift

    case "$service" in
        pg)
            docker_install_pg "$@"
            ;;
        forgejo)
            docker_install_forgejo "$@"
            ;;
        mattermost)
            docker_install_mattermost "$@"
            ;;
        "")
            echo "usage: docker install <service> [version]" >&2
            return 1
            ;;
        *)
            echo "57u44: unknown service: $service" >&2
            return 1
            ;;
    esac
}
