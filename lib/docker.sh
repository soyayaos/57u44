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

# .env at the project root holds custom per-container variables, one per
# line as "<CONTAINER_NAME>_<KEY>=<VALUE>" (e.g.
# 57u44_mattermost_11_MAX_TOKENS=123). See _docker_custom_env_args.
DOCKER_ENV_FILE="${DOCKER_ENV_FILE:-$(cd -- "$_DOCKER_LIB_DIR/.." >/dev/null 2>&1 && pwd -P)/.env}"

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

DOCKER_MATTERMOST_DEFAULT_VERSION=11

# _docker_service_published_ports SERVICE — prints, one per line as
# HOST:CONTAINER/PROTO, the ports every container of SERVICE must
# publish on the host. Used both when installing and when recreating on
# restart, so a port added here reaches already-installed containers.
#
# Mattermost's calls plugin needs its RTC port reachable straight from
# clients: WebRTC media is UDP (TCP as fallback) and doesn't go through
# the HTTP reverse proxy that serves the rest of the app.
_docker_service_published_ports() {
    case "$1" in
        mattermost) printf '%s\n' 8443:8443/udp 8443:8443/tcp ;;
    esac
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

# boky/postfix has no bare-major floating tags (no "5", no "release-5"
# like mattermost) — only full semver releases (e.g. "5.1.0") plus the
# floating "latest"/"edge" tags. So VERSION here is spliced directly
# into the image tag, same as docker_install_pg/docker_install_forgejo.
DOCKER_POSTFIX_DEFAULT_VERSION=5.1.0

# Custom postfix init scripts: boky/postfix runs every *.sh file found
# under /docker-init.d/ at the end of its startup script (see "Using
# custom init scripts" in the image's README). Bind-mounted read-only
# from docker/postfix/config at the project root — checked into the
# repo, unlike tmp/docker's gitignored runtime data — so scripts there
# (e.g. header-masking) apply to every postfix container this installs.
DOCKER_POSTFIX_INIT_DIR="${DOCKER_POSTFIX_INIT_DIR:-$(cd -- "$_DOCKER_LIB_DIR/.." >/dev/null 2>&1 && pwd -P)/docker/postfix/config}"

# docker_install_postfix [VERSION] — installs a boky/postfix SMTP relay
# ("postfix null client", default version 5.1.0) on a network chosen
# interactively, with a fixed free IP. It's meant to be used by other
# containers on the same network as their outgoing mail relay, on port
# 587 (the image's submission port; port 25 isn't exposed).
#
# Prompts for the space-separated list of sender domains allowed to
# relay mail (ALLOWED_SENDER_DOMAINS) — postfix refuses to start
# without either that or ALLOW_EMPTY_SENDER_DOMAINS set, so an empty
# answer here sets ALLOW_EMPTY_SENDER_DOMAINS=true instead.
#
# DOCKER_POSTFIX_INIT_DIR is bind-mounted at /docker-init.d:ro when it
# exists. Persistent data under tmp/docker/<NETWORK>/<CONTAINER_NAME>:
# the mail queue (/var/spool/postfix), generated DKIM keys
# (/etc/opendkim/keys), and TLS certs consumed by a custom init script
# (/opt/certs) — so a container restart doesn't lose in-flight mail,
# force re-generating (and re-publishing in DNS) DKIM keys, or drop
# certs that aren't baked into the image. The image re-chowns
# /var/spool/postfix itself on startup (it starts as root, same as
# postgres/forgejo — see SKIP_ROOT_SPOOL_CHOWN in the README), so no
# manual chown is needed here (unlike mattermost).
docker_install_postfix() {
    local version="${1:-$DOCKER_POSTFIX_DEFAULT_VERSION}"
    local network_subnet network_name name ip domains data_dir
    local -a custom_env_args=() domain_env_args=() init_volume_args=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    _docker_prompt_network network_subnet network_name || return 1

    name="57u44_postfix_${version}"

    if docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name already exists" >&2
        return 1
    fi

    read -r -p "allowed sender domains (space-separated, empty to allow any): " domains
    if [[ -n "$domains" ]]; then
        domain_env_args=(-e "ALLOWED_SENDER_DOMAINS=$domains")
    else
        domain_env_args=(-e "ALLOW_EMPTY_SENDER_DOMAINS=true")
    fi

    if [[ -d "$DOCKER_POSTFIX_INIT_DIR" ]]; then
        init_volume_args=(-v "$DOCKER_POSTFIX_INIT_DIR:/docker-init.d:ro")
    fi

    ip=$(cache_docker_container_next_free_ip "$network_subnet") || return 1
    data_dir=$(docker_container_data_dir "$network_name" "$name") || return 1
    mkdir -p "$data_dir"/{spool,dkim-keys,certs} || {
        echo "57u44: failed to create data dirs under $data_dir" >&2
        return 1
    }
    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    if ! docker run -d \
        --name "$name" \
        --network "$network_name" \
        --ip "$ip" \
        "${domain_env_args[@]}" \
        "${init_volume_args[@]}" \
        -v "$data_dir/spool:/var/spool/postfix" \
        -v "$data_dir/dkim-keys:/etc/opendkim/keys" \
        -v "$data_dir/certs:/opt/certs" \
        "${custom_env_args[@]}" \
        "boky/postfix:$version" >/dev/null
    then
        echo "57u44: failed to start $name" >&2
        return 1
    fi

    cache_docker_container_add "$name" "$network_subnet" "$ip" "postfix" "$version"

    echo "installed $name on $network_name ($ip)"
    echo "SMTP relay on $ip:587"
}

# _docker_uptime_since RFC3339_TIMESTAMP — prints a short human-readable
# duration ("2d 5h", "5h 12m", "12m 3s" or "3s") elapsed since the given
# timestamp (as found in `docker inspect`'s .State.StartedAt). Prints
# "-" if the timestamp can't be parsed.
_docker_uptime_since() {
    local started="$1" started_epoch now_epoch diff days hours mins secs

    started_epoch=$(date -d "$started" +%s 2>/dev/null) || { printf '-'; return; }
    now_epoch=$(date +%s)
    diff=$(( now_epoch - started_epoch ))
    (( diff < 0 )) && diff=0

    days=$(( diff / 86400 ))
    hours=$(( (diff % 86400) / 3600 ))
    mins=$(( (diff % 3600) / 60 ))
    secs=$(( diff % 60 ))

    if (( days > 0 )); then
        printf '%dd %dh' "$days" "$hours"
    elif (( hours > 0 )); then
        printf '%dh %dm' "$hours" "$mins"
    elif (( mins > 0 )); then
        printf '%dm %ds' "$mins" "$secs"
    else
        printf '%ds' "$secs"
    fi
}

# _docker_ps_print_network SUBNET NAME — prints one network's container
# table: a header line with the network's name and CIDR, then a row per
# container currently attached to it (running or not), each with its
# IP inside the network, uptime, status, and (for running containers)
# memory and CPU usage from `docker stats`.
_docker_ps_print_network() {
    local subnet="$1" name="$2"
    local -a cids=() cnames=()
    local cid cname

    printf '\n== %s (%s) ==\n' "$name" "$subnet"

    while IFS=$'\t' read -r cid cname; do
        [[ -n "$cid" ]] || continue
        cids+=("$cid")
        cnames+=("$cname")
    done < <(docker ps -a --filter "network=$name" --format '{{.ID}}'$'\t''{{.Names}}' 2>/dev/null)

    if (( ${#cnames[@]} == 0 )); then
        printf '  (no containers)\n'
        return 0
    fi

    # One `docker stats` call for every running container, instead of one
    # call per container, so this stays fast on networks with many services.
    local -A stat_cpu=() stat_mem=()
    while IFS=$'\t' read -r sname scpu smem; do
        [[ -n "$sname" ]] || continue
        stat_cpu["$sname"]="$scpu"
        stat_mem["$sname"]="$smem"
    done < <(docker stats --no-stream --format '{{.Name}}'$'\t''{{.CPUPerc}}'$'\t''{{.MemUsage}}' "${cnames[@]}" 2>/dev/null)

    local ip status started uptime mem cpu i
    printf '  %-22s %-15s %-10s %-10s %-24s %-8s\n' "NAME" "IP" "UPTIME" "STATUS" "MEM" "CPU"
    for i in "${!cnames[@]}"; do
        cname="${cnames[$i]}"
        cid="${cids[$i]}"

        ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$name\").IPAddress}}" "$cid" 2>/dev/null)
        status=$(docker inspect --format '{{.State.Status}}' "$cid" 2>/dev/null)

        if [[ "$status" == "running" ]]; then
            started=$(docker inspect --format '{{.State.StartedAt}}' "$cid" 2>/dev/null)
            uptime=$(_docker_uptime_since "$started")
            mem="${stat_mem[$cname]:--}"
            cpu="${stat_cpu[$cname]:--}"
        else
            uptime="-"
            mem="-"
            cpu="-"
        fi

        printf '  %-22s %-15s %-10s %-10s %-24s %-8s\n' \
            "$cname" "${ip:--}" "$uptime" "${status:--}" "$mem" "$cpu"
    done
}

# docker_ps [CIDR] — lists, per network, the containers attached to it:
# name, IP, uptime, status and (for running containers) memory/CPU
# usage. With no argument, lists every network known to 57u44; given a
# CIDR (same normalization as docker_network_new/rm — a bare IP gets
# the default /24 mask appended), lists only that one.
docker_ps() {
    local requested="${1:-}" subnet=""
    local -a subnets=() names=()

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if [[ -n "$requested" ]]; then
        if ! subnet=$(_docker_normalize_cidr "$requested"); then
            echo "57u44: invalid CIDR: $requested" >&2
            return 1
        fi
    fi

    local net_subnet net_name
    while IFS=$'\t' read -r net_subnet net_name; do
        [[ -n "$net_subnet" ]] || continue
        [[ -n "$subnet" && "$net_subnet" != "$subnet" ]] && continue
        subnets+=("$net_subnet")
        names+=("$net_name")
    done < <(cache_docker_network_rows)

    if [[ -n "$subnet" && ${#subnets[@]} -eq 0 ]]; then
        echo "57u44: unknown network: $subnet" >&2
        return 1
    fi

    if (( ${#subnets[@]} == 0 )); then
        echo "57u44: no docker networks yet, run 'docker network new' first" >&2
        return 0
    fi

    local i
    for i in "${!subnets[@]}"; do
        _docker_ps_print_network "${subnets[$i]}" "${names[$i]}"
    done
}

# docker_restart NAME — restarts a docker container by name (any
# container docker knows about, not just ones tracked by 57u44), by
# recreating it from its own inspected config (image, network, IP,
# volumes, env). A plain `docker restart` only stops/starts the existing
# process without touching its config — env vars are fixed at
# container-creation time, so .env changes (see _docker_custom_env_args)
# would never take effect. Recreating instead replays the container's
# previous env and then overlays the current .env values on top of it (a
# later "-e KEY=..." always wins over an earlier one for the same key),
# so this also picks up variables that were added to .env after the
# container was first installed. Published ports are handled the same
# way: the container's existing ones are replayed, then whatever its
# service requires (see _docker_service_published_ports) is added on top
# if missing — so a container installed before its service started
# needing a port gets it on restart. Anything else not tracked by 57u44
# itself (restart policy, custom entrypoint) isn't reproduced, since none
# of 57u44's installers use those.
#
# The old container is stopped and renamed out of the way rather than
# removed outright, so that if the recreated one fails to start (bad
# image, IP conflict, ...) the original is renamed back and restarted
# instead of leaving the service down with nothing to roll back to.
docker_restart() {
    local name="${1:-}" image network ip mode line src dst rw backup host_ip host_port port spec
    local -a env_args=() mount_args=() custom_env_args=() network_args=() cmd_args=() port_args=()
    local -A bound_ports=()

    if [[ -z "$name" ]]; then
        echo "usage: docker restart <name>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name not found" >&2
        return 1
    fi

    image=$(docker inspect --format '{{.Config.Image}}' "$name")
    network=$(docker inspect --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$name")
    # --ip only works on user-defined networks (which is all 57u44 ever
    # creates via `docker network new`); docker's built-in "bridge",
    # "host" and "none" pseudo-networks reject it.
    if [[ -n "$network" && "$network" != "bridge" && "$network" != "host" && "$network" != "none" ]]; then
        ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$network\").IPAddress}}" "$name")
        network_args=(--network "$network")
        [[ -n "$ip" ]] && network_args+=(--ip "$ip")
    elif [[ -n "$network" ]]; then
        network_args=(--network "$network")
    fi

    while IFS= read -r line; do
        [[ -n "$line" ]] && env_args+=(-e "$line")
    done < <(docker inspect --format '{{range .Config.Env}}{{.}}{{"\n"}}{{end}}' "$name")

    while IFS=$'\t' read -r src dst rw; do
        [[ -n "$src" ]] || continue
        mode="rw"
        [[ "$rw" == "false" ]] && mode="ro"
        mount_args+=(-v "$src:$dst:$mode")
    done < <(docker inspect --format '{{range .Mounts}}{{.Source}}'$'\t''{{.Destination}}'$'\t''{{.RW}}{{"\n"}}{{end}}' "$name")

    # HostIp goes last: it's usually empty, and a leading empty tab-separated
    # field would be swallowed by read (tab is IFS whitespace).
    while IFS=$'\t' read -r port host_port host_ip; do
        [[ -n "$port" ]] || continue
        bound_ports["$port"]=1
        if [[ -n "$host_ip" ]]; then
            port_args+=(-p "$host_ip:$host_port:$port")
        else
            port_args+=(-p "$host_port:$port")
        fi
    done < <(docker inspect --format '{{range $port, $bindings := .HostConfig.PortBindings}}{{range $bindings}}{{$port}}'$'\t''{{.HostPort}}'$'\t''{{.HostIp}}{{"\n"}}{{end}}{{end}}' "$name")

    # spec is HOST:CONTAINER/PROTO; the inspect keys above are CONTAINER/PROTO.
    while IFS= read -r spec; do
        [[ -n "$spec" && -z "${bound_ports[${spec#*:}]:-}" ]] || continue
        port_args+=(-p "$spec")
    done < <(_docker_service_published_ports "$(cache_docker_container_service "$name")")

    # Config.Cmd always reflects the effective command, whether it's the
    # image's own default (postgres, forgejo, mattermost, postfix — none
    # of 57u44's installers override it) or a runtime override, so
    # replaying it back is always safe and keeps recreation from
    # silently falling back to the image's default command for a
    # container that had a custom one.
    while IFS= read -r line; do
        [[ -n "$line" ]] && cmd_args+=("$line")
    done < <(docker inspect --format '{{range .Config.Cmd}}{{.}}{{"\n"}}{{end}}' "$name")

    mapfile -d '' custom_env_args < <(_docker_custom_env_args "$name")

    backup="${name}_57u44_bak_$$"

    if ! docker stop "$name" >/dev/null; then
        echo "57u44: failed to stop $name" >&2
        return 1
    fi

    if ! docker rename "$name" "$backup" >/dev/null; then
        echo "57u44: failed to rename $name out of the way, restarting it as-is" >&2
        docker start "$name" >/dev/null
        return 1
    fi

    if docker run -d \
        --name "$name" \
        "${network_args[@]}" \
        "${port_args[@]}" \
        "${env_args[@]}" \
        "${custom_env_args[@]}" \
        "${mount_args[@]}" \
        "$image" \
        "${cmd_args[@]}" >/dev/null
    then
        docker rm -f "$backup" >/dev/null
        echo "restarted $name (recreated to pick up .env changes)"
        return 0
    fi

    echo "57u44: failed to recreate $name, rolling back to the previous container" >&2
    docker rename "$backup" "$name" >/dev/null
    docker start "$name" >/dev/null
    return 1
}

# docker_shell NAME — opens an interactive shell inside a running docker
# container, auto-detecting which shell the image actually has: prefers
# bash, falling back to sh (many minimal images, e.g. alpine-based, ship
# only sh).
docker_shell() {
    local name="${1:-}"

    if [[ -z "$name" ]]; then
        echo "usage: docker shell <name>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name not found" >&2
        return 1
    fi

    docker exec -it "$name" sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
}

# docker_port NAME — lists a container's published ports (host -> container),
# like `docker port`; says so explicitly when there are none, since docker
# itself prints nothing in that case — and also when the container isn't
# running, because port mappings only exist for a running container.
docker_port() {
    local name="${1:-}" out running

    if [[ -z "$name" ]]; then
        echo "usage: docker port <name>" >&2
        return 1
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "57u44: docker not found" >&2
        return 1
    fi

    if ! docker inspect "$name" >/dev/null 2>&1; then
        echo "57u44: container $name not found" >&2
        return 1
    fi

    running=$(docker inspect --format '{{.State.Running}}' "$name")
    if [[ "$running" != "true" ]]; then
        echo "$name: not running (ports are only mapped while a container runs)"
        return 1
    fi

    out=$(docker port "$name") || return 1
    if [[ -z "$out" ]]; then
        echo "$name: no published ports"
    else
        printf '%s\n' "$out"
    fi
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
        postfix)
            docker_install_postfix "$@"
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
